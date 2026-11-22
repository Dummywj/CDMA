function res = link_structural_cost(widthTable, modelPath, includeSensitivity)
%LINK_STRUCTURAL_COST Device-level structural sky130 area cost function (Rev 3).
%   res = link_structural_cost(widthTable)
%   res = link_structural_cost(widthTable, modelPath, includeSensitivity)
%
%   widthTable: JSON file path (char/string) or decoded width-table struct.
%   Returns struct with fields:
%     name, logicArea, inferredMemBits, storageArea, totalArea, storageUm2PerBit,
%     perModule, perDeviceClass, perNode, nodeSensitivity (if includeSensitivity).

costDir = fileparts(mfilename('fullpath'));
if nargin < 2 || isempty(modelPath)
    modelPath = fullfile(costDir, 'structural_area_model.json');
end
if nargin < 3 || isempty(includeSensitivity)
    includeSensitivity = true;
end

if ischar(widthTable) || isstring(widthTable)
    cfg = jsondecode(fileread(char(widthTable)));
else
    cfg = widthTable;
end

persistent cachedModel cachedPath
if isempty(cachedModel) || ~strcmp(cachedPath, char(modelPath))
    cachedModel = jsondecode(fileread(char(modelPath)));
    cachedPath = char(modelPath);
end
model = cachedModel;

res = eval_core(cfg, model);
res.storageUm2PerBit = double(model.unit_costs.storage.coeffs(1));
res.modelVersion = model.version;

if includeSensitivity
    sens = struct();
    nodeKeys = fieldnames(cfg.nodes);
    for k = 1:numel(nodeKeys)
        nk = nodeKeys{k};
        wf = double(cfg.nodes.(nk));
        cw = cfg; cw.nodes.(nk) = [wf(1) + 1; wf(2)];
        rw = eval_core(cw, model);
        cf = cfg; cf.nodes.(nk) = [wf(1); wf(2) + 1];
        rf = eval_core(cf, model);
        sens.(nk) = struct( ...
            'dLogic_dW',   round(rw.logicArea - res.logicArea, 2), ...
            'dStorage_dW', round(rw.storageArea - res.storageArea, 2), ...
            'dTotal_dW',   round(rw.totalArea - res.totalArea, 2), ...
            'dLogic_dF',   round(rf.logicArea - res.logicArea, 2), ...
            'dTotal_dF',   round(rf.totalArea - res.totalArea, 2));
    end
    vkeys = {'q', 'branchWidth', 'metricWidth', 'depth', 'shift'};
    for k = 1:numel(vkeys)
        vk = vkeys{k};
        cv = cfg;
        if isfield(cv.vit, vk) && ~isempty(cv.vit.(vk))
            cur = double(cv.vit.(vk));
        elseif strcmp(vk, 'depth')
            cur = 192;
        else
            cur = 0;
        end
        if strcmp(vk, 'depth') && cur >= 192
            cv.vit.(vk) = cur - 1;
            sgn = -1;
        else
            cv.vit.(vk) = cur + 1;
            sgn = 1;
        end
        rv = eval_core(cv, model);
        sens.(['vit_' vk]) = struct( ...
            'dLogic_dParam',   round(sgn * (rv.logicArea - res.logicArea), 2), ...
            'dStorage_dParam', round(sgn * (rv.storageArea - res.storageArea), 2), ...
            'dTotal_dParam',   round(sgn * (rv.totalArea - res.totalArea), 2));
    end
    res.nodeSensitivity = sens;
end
end

function out = eval_core(cfg, model)
classes = {'adder','multiplier','squarer','const_mul','comparator','quantiser','mux','ff','storage','control'};
mods = {'rx_pn_gen','rx_agc','rx_mf','rx_delay_buf','rx_searcher','rx_fingers','rx_pilot_ma','rx_mrc_deint','rx_viterbi','rx_top_control'};

uc = model.unit_costs;
scales = model.class_scales;
ctrls = model.control_constants_um2;

zeroCls = struct();
for k = 1:numel(classes), zeroCls.(classes{k}) = 0; end

perMod = struct();
for k = 1:numel(mods)
    perMod.(mods{k}) = struct('logicArea', 0, 'inferredMemBits', 0, 'storageArea', 0, 'totalArea', 0, 'byDeviceClass', zeroCls);
end
byCls = zeroCls;
byNode = struct();

    function acc_op(mod, node, cls, rawArea, memBits)
        if nargin < 5, memBits = 0; end
        area = rawArea * double(scales.(cls));
        perMod.(mod).byDeviceClass.(cls) = perMod.(mod).byDeviceClass.(cls) + area;
        byCls.(cls) = byCls.(cls) + area;
        if ~isfield(byNode, node)
            byNode.(node) = struct('logicArea', 0, 'storageArea', 0, 'totalArea', 0);
        end
        if strcmp(cls, 'storage')
            perMod.(mod).inferredMemBits = perMod.(mod).inferredMemBits + memBits;
            perMod.(mod).storageArea = perMod.(mod).storageArea + area;
            byNode.(node).storageArea = byNode.(node).storageArea + area;
        else
            perMod.(mod).logicArea = perMod.(mod).logicArea + area;
            byNode.(node).logicArea = byNode.(node).logicArea + area;
        end
        perMod.(mod).totalArea = perMod.(mod).totalArea + area;
        byNode.(node).totalArea = byNode.(node).totalArea + area;
    end

    function a = u_add(cnt, w, isNeg)
        if nargin < 3, isNeg = false; end
        c = double(uc.adder.coeffs);
        base = c(1) + c(2) * w;
        if isNeg, base = base * double(uc.negator_to_adder_ratio); end
        a = cnt * base;
    end

    function a = u_mul(cnt, wa, wb)
        c = double(uc.multiplier.coeffs);
        a = cnt * (c(1) + c(2) * wa * wb + c(3) * (wa + wb));
    end

    function a = u_sq(cnt, w)
        c = double(uc.squarer.coeffs);
        a = cnt * (c(1) + c(2) * w * w + c(3) * w);
    end

    function a = u_cmul(cnt, wa, wc, isMux16)
        if isMux16, c = double(uc.const_mul_mux16.coeffs);
        else,       c = double(uc.const_mul_mux4.coeffs); end
        a = cnt * (c(1) + c(2) * wa * wc + c(3) * wa + c(4) * wc);
    end

    function a = u_cmp(cnt, w)
        c = double(uc.comparator.coeffs);
        a = cnt * (c(1) + c(2) * w);
    end

    function a = u_quant(cnt, inW, inF, outW, outF)
        c = double(uc.quantiser.coeffs);
        sh = inF - outF;
        iIn = inW - inF - 1;
        iOut = outW - outF - 1;
        if sh > 0, wRnd = max(0, inW - sh + 1); else, wRnd = 0; end
        sat = double(iIn > iOut || (sh > 0 && iIn == iOut));
        if sat > 0, wEx = max(1, iIn - iOut + 1); else, wEx = 0; end
        a = cnt * (c(1) * wRnd + c(2) * outW + c(3) * sat * wEx);
    end

    function a = u_mux(cnt, k, w)
        if k == 2
            a = cnt * double(uc.mux2.coeffs(1)) * w;
        else
            a = cnt * double(uc.mux_wide.coeffs(1)) * (k - 1) * w;
        end
    end

    function a = u_ff(cnt, w, ftype)
        a = cnt * double(uc.(['ff_' ftype]).coeffs(1)) * w;
    end

    function a = u_stor(bits)
        a = double(uc.storage.coeffs(1)) * bits;
    end

    function add_fx_add(mod, node, cnt, aw, af, bw, bf, ow, of)
        mf = max(af, bf);
        sw = max(aw + (mf - af), bw + (mf - bf)) + 1;
        acc_op(mod, node, 'adder', u_add(cnt, sw, false));
        acc_op(mod, node, 'quantiser', u_quant(cnt, sw, mf, ow, of));
    end

% 1. rx_pn_gen
acc_op('rx_pn_gen', 'control', 'control', double(ctrls.rx_pn_gen));

% 2. rx_delay_buf
wMfOut = nw(cfg, 'mf_out'); fMfOut = nf(cfg, 'mf_out');
acc_op('rx_delay_buf', 'mf_out', 'storage', u_stor(96 * 2 * wMfOut), 96 * 2 * wMfOut);
acc_op('rx_delay_buf', 'mf_out', 'mux', u_mux(2, 2, 2 * wMfOut));
acc_op('rx_delay_buf', 'control', 'control', double(ctrls.rx_delay_buf));

% 3. rx_agc
wAdc = nw(cfg, 'adc_out'); fAdc = nf(cfg, 'adc_out');
wDet = nw(cfg, 'agc_detector'); fDet = nf(cfg, 'agc_detector');
wDetEff = weff(cfg, 'adc_out', 'agc_detector');
wSq = nw(cfg, 'agc_sq'); fSq = nf(cfg, 'agc_sq');
wAcc = nw(cfg, 'agc_acc'); fAcc = nf(cfg, 'agc_acc');
wTh = max(nw(cfg, 'agc_threshLo'), nw(cfg, 'agc_threshHi'));
cmpW = max(wAcc, wTh);

acc_op('rx_agc', 'agc_detector', 'quantiser', u_quant(2, wAdc, fAdc, wDet, fDet));
acc_op('rx_agc', 'agc_detector', 'ff', u_ff(2, wDet, 'dffe'));
acc_op('rx_agc', 'agc_detector', 'mux', u_mux(1, 2, wDet));
acc_op('rx_agc', 'agc_sq', 'squarer', u_sq(1, wDetEff));
acc_op('rx_agc', 'agc_sq', 'ff', u_ff(1, 2 * wDet, 'dffe'));
acc_op('rx_agc', 'agc_sq', 'adder', u_add(1, 2 * wDet + 1, false));
acc_op('rx_agc', 'agc_sq', 'quantiser', u_quant(1, 2 * wDet + 1, 2 * fDet, wSq, fSq));
acc_op('rx_agc', 'agc_sq', 'ff', u_ff(1, wSq, 'dffe'));
add_fx_add('rx_agc', 'agc_acc', 1, wAcc, fAcc, wSq, fSq, wAcc, fAcc);
acc_op('rx_agc', 'agc_acc', 'ff', u_ff(1, wAcc, 'sdffe'));
acc_op('rx_agc', 'agc_acc', 'comparator', u_cmp(2, cmpW));
acc_op('rx_agc', 'control', 'control', double(ctrls.rx_agc));

% 4. rx_mf
wMfIn = nw(cfg, 'mf_input'); fMfIn = nf(cfg, 'mf_input');
wMfInEff = weff(cfg, 'adc_out', 'mf_input');
wMfCoef = nw(cfg, 'mf_coef'); fMfCoef = nf(cfg, 'mf_coef');
wMfCoefEff = min(wMfCoef, max(2, 1 + fMfCoef));
wMfProd = nw(cfg, 'mf_product'); fMfProd = nf(cfg, 'mf_product');
wMfAcc = nw(cfg, 'mf_acc'); fMfAcc = nf(cfg, 'mf_acc');

acc_op('rx_mf', 'mf_input', 'quantiser', u_quant(2, wAdc, fAdc, wMfIn, fMfIn));
acc_op('rx_mf', 'mf_input', 'ff', u_ff(2, wMfIn, 'dffe'));
acc_op('rx_mf', 'mf_input', 'ff', u_ff(94, wMfIn, 'sdffe'));
acc_op('rx_mf', 'mf_input', 'mux', u_mux(6, 16, wMfIn));
acc_op('rx_mf', 'mf_product', 'const_mul', u_cmul(6, wMfInEff, wMfCoefEff, true));
acc_op('rx_mf', 'mf_product', 'quantiser', u_quant(6, wMfInEff + wMfCoefEff, fMfIn + fMfCoef, wMfProd, fMfProd));
add_fx_add('rx_mf', 'mf_acc', 6, wMfAcc, fMfAcc, wMfProd, fMfProd, wMfAcc, fMfAcc);
acc_op('rx_mf', 'mf_acc', 'ff', u_ff(2, wMfAcc, 'sdffe'));
acc_op('rx_mf', 'mf_out', 'quantiser', u_quant(2, wMfAcc, fMfAcc, wMfOut, fMfOut));
acc_op('rx_mf', 'mf_out', 'ff', u_ff(2, wMfOut, 'sdffe'));
acc_op('rx_mf', 'control', 'control', double(ctrls.rx_mf));

% 5. rx_searcher
wSIn = nw(cfg, 'search_input'); fSIn = nf(cfg, 'search_input');
wSInEff = weff(cfg, 'mf_out', 'search_input');
wSDes = nw(cfg, 'search_despread'); fSDes = nf(cfg, 'search_despread');
wSCoh = nw(cfg, 'search_cohAcc'); fSCoh = nf(cfg, 'search_cohAcc');
wSScl = nw(cfg, 'search_cohScaled'); fSScl = nf(cfg, 'search_cohScaled');
wSSq = nw(cfg, 'search_sq'); fSSq = nf(cfg, 'search_sq');
wSInst = nw(cfg, 'search_instEnergy'); fSInst = nf(cfg, 'search_instEnergy');
wSDiff = nw(cfg, 'search_iirDiff'); fSDiff = nf(cfg, 'search_iirDiff');
wSStep = nw(cfg, 'search_iirStep'); fSStep = nf(cfg, 'search_iirStep');
wSAvg = nw(cfg, 'search_avgEnergy'); fSAvg = nf(cfg, 'search_avgEnergy');
wSFlr = nw(cfg, 'search_floorSum'); fSFlr = nf(cfg, 'search_floorSum');
cmpF = max(fSAvg, fSFlr);
sCmpW = max(wSAvg + cmpF - fSAvg + 10, wSFlr + cmpF - fSFlr + 4);

acc_op('rx_searcher', 'search_cohAcc', 'storage', u_stor(64 * 2 * wSCoh), 64 * 2 * wSCoh);
acc_op('rx_searcher', 'search_instEnergy', 'storage', u_stor(64 * wSInst), 64 * wSInst);
acc_op('rx_searcher', 'search_avgEnergy', 'storage', u_stor(64 * wSAvg), 64 * wSAvg);

acc_op('rx_searcher', 'search_input', 'quantiser', u_quant(2, wMfOut, fMfOut, wSIn, fSIn));
acc_op('rx_searcher', 'search_despread', 'adder', u_add(2, wSInEff + 1, true));
acc_op('rx_searcher', 'search_despread', 'mux', u_mux(4, 2, wSInEff + 1));
add_fx_add('rx_searcher', 'search_despread', 2, wSInEff + 1, fSIn, wSInEff + 1, fSIn, wSDes, fSDes);
add_fx_add('rx_searcher', 'search_cohAcc', 2, wSCoh, fSCoh, wSDes, fSDes, wSCoh, fSCoh);
acc_op('rx_searcher', 'search_cohScaled', 'quantiser', u_quant(2, wSCoh, fSCoh + 10, wSScl, fSScl));
acc_op('rx_searcher', 'search_cohScaled', 'ff', u_ff(2, wSScl, 'dffe'));

acc_op('rx_searcher', 'search_sq', 'squarer', u_sq(2, wSScl));
acc_op('rx_searcher', 'search_sq', 'adder', u_add(1, 2 * wSScl + 1, false));
acc_op('rx_searcher', 'search_sq', 'quantiser', u_quant(1, 2 * wSScl + 1, 2 * fSScl, wSSq, fSSq));
acc_op('rx_searcher', 'search_sq', 'ff', u_ff(1, wSSq, 'dffe'));

add_fx_add('rx_searcher', 'search_instEnergy', 1, wSInst, fSInst, wSSq, fSSq, wSInst, fSInst);
acc_op('rx_searcher', 'search_avgEnergy', 'quantiser', u_quant(1, wSInst, fSInst, wSAvg, fSAvg));
add_fx_add('rx_searcher', 'search_iirDiff', 1, wSInst, fSInst, wSAvg, fSAvg, wSDiff, fSDiff);
acc_op('rx_searcher', 'search_iirStep', 'mux', u_mux(1, 4, wSDiff + 2));
acc_op('rx_searcher', 'search_iirStep', 'quantiser', u_quant(1, wSDiff + 2, fSDiff + 3, wSStep, fSStep));
add_fx_add('rx_searcher', 'search_avgEnergy', 1, wSAvg, fSAvg, wSStep, fSStep, wSAvg, fSAvg);
acc_op('rx_searcher', 'search_avgEnergy', 'mux', u_mux(1, 2, wSAvg));

add_fx_add('rx_searcher', 'search_floorSum', 1, wSFlr, fSFlr, wSAvg, fSAvg, wSFlr, fSFlr);
acc_op('rx_searcher', 'search_floorSum', 'ff', u_ff(1, wSFlr, 'sdffe'));
acc_op('rx_searcher', 'search_avgEnergy', 'ff', u_ff(4, wSAvg, 'sdffe'));
acc_op('rx_searcher', 'search_avgEnergy', 'mux', u_mux(4, 2, wSAvg));
acc_op('rx_searcher', 'search_avgEnergy', 'multiplier', u_mul(1, wSAvg, 8));
acc_op('rx_searcher', 'search_floorSum', 'adder', u_add(4, sCmpW, false));
acc_op('rx_searcher', 'search_avgEnergy', 'adder', u_add(2, wSAvg + 5, false));
acc_op('rx_searcher', 'search_avgEnergy', 'comparator', u_cmp(4, wSAvg));
acc_op('rx_searcher', 'search_avgEnergy', 'comparator', u_cmp(2, wSAvg + 5));
acc_op('rx_searcher', 'search_floorSum', 'comparator', u_cmp(2, sCmpW));
acc_op('rx_searcher', 'control', 'control', double(ctrls.rx_searcher));

% 6. rx_fingers
wFIn = nw(cfg, 'finger_input'); fFIn = nf(cfg, 'finger_input');
wFInEff = weff(cfg, 'mf_out', 'finger_input');
wFDes = nw(cfg, 'finger_despread'); fFDes = nf(cfg, 'finger_despread');
wPAcc = nw(cfg, 'pilot_acc'); fPAcc = nf(cfg, 'pilot_acc');
wPSh = nw(cfg, 'pilot_shift'); fPSh = nf(cfg, 'pilot_shift');
wPC = nw(cfg, 'pilot_scaleCoef'); fPC = nf(cfg, 'pilot_scaleCoef');
wPSym = nw(cfg, 'pilot_sym'); fPSym = nf(cfg, 'pilot_sym');
wRAcc = nw(cfg, 'rake_acc'); fRAcc = nf(cfg, 'rake_acc');
wRSh = nw(cfg, 'rake_shift'); fRSh = nf(cfg, 'rake_shift');
wRC = nw(cfg, 'rake_scaleCoef'); fRC = nf(cfg, 'rake_scaleCoef');
wRSym = nw(cfg, 'rake_sym'); fRSym = nf(cfg, 'rake_sym');

mulA = max(wPSh, wRSh);
mulBEff = max(min(wPC, max(2, 1 + fPC)), min(wRC, max(2, 2 + fRC)));
mulBRaw = max(wPC, wRC);

acc_op('rx_fingers', 'finger_input', 'quantiser', u_quant(2, wMfOut, fMfOut, wFIn, fFIn));
acc_op('rx_fingers', 'finger_despread', 'adder', u_add(2, wFInEff + 1, true));
acc_op('rx_fingers', 'finger_despread', 'adder', u_add(2, wFInEff + 2, false));
acc_op('rx_fingers', 'finger_despread', 'quantiser', u_quant(2, wFInEff + 2, fFIn, wFDes, fFDes));
acc_op('rx_fingers', 'finger_despread', 'adder', u_add(2, wFDes + 1, true));
acc_op('rx_fingers', 'finger_despread', 'mux', u_mux(4, 2, wFDes + 1));

add_fx_add('rx_fingers', 'pilot_acc', 2, wPAcc, fPAcc, wFDes + 1, fFDes, wPAcc, fPAcc);
add_fx_add('rx_fingers', 'rake_acc', 2, wRAcc, fRAcc, wFDes + 1, fFDes, wRAcc, fRAcc);
acc_op('rx_fingers', 'pilot_acc', 'ff', u_ff(4, wPAcc, 'dffe'));
acc_op('rx_fingers', 'rake_acc', 'ff', u_ff(4, wRAcc, 'dffe'));
acc_op('rx_fingers', 'pilot_acc', 'mux', u_mux(4, 2, wPAcc));
acc_op('rx_fingers', 'rake_acc', 'mux', u_mux(4, 2, wRAcc));

acc_op('rx_fingers', 'pilot_shift', 'quantiser', u_quant(1, wPAcc, fPAcc + 6, wPSh, fPSh));
acc_op('rx_fingers', 'rake_shift', 'quantiser', u_quant(1, wRAcc, fRAcc + 6, wRSh, fRSh));
acc_op('rx_fingers', 'pilot_sym', 'mux', u_mux(1, 2, mulA));
acc_op('rx_fingers', 'pilot_sym', 'const_mul', u_cmul(1, mulA, mulBEff, false));
acc_op('rx_fingers', 'pilot_sym', 'quantiser', u_quant(1, mulA + mulBRaw, fPSh + fPC, wPSym, fPSym));
acc_op('rx_fingers', 'rake_sym', 'quantiser', u_quant(1, mulA + mulBRaw, fRSh + fRC, wRSym, fRSym));
acc_op('rx_fingers', 'pilot_sym', 'ff', u_ff(4, wPSym, 'dffe'));
acc_op('rx_fingers', 'rake_sym', 'ff', u_ff(4, wRSym, 'dffe'));
acc_op('rx_fingers', 'control', 'control', double(ctrls.rx_fingers));

% 7. rx_pilot_ma
wPMa = nw(cfg, 'pilot_maAcc'); fPMa = nf(cfg, 'pilot_maAcc');
wHHat = nw(cfg, 'pilot_hHat'); fHHat = nf(cfg, 'pilot_hHat');

acc_op('rx_pilot_ma', 'pilot_sym', 'storage', u_stor(254 * (2 * wPSym + 17)), 254 * (2 * wPSym + 17));
acc_op('rx_pilot_ma', 'rake_sym', 'storage', u_stor(126 * (2 * wRSym + 1)), 126 * (2 * wRSym + 1));
acc_op('rx_pilot_ma', 'pilot_sym', 'ff', u_ff(4, wPSym, 'dffe'));
acc_op('rx_pilot_ma', 'rake_sym', 'ff', u_ff(8, wRSym, 'dffe'));
acc_op('rx_pilot_ma', 'pilot_maAcc', 'ff', u_ff(8, wPMa, 'sdffe'));
acc_op('rx_pilot_ma', 'pilot_maAcc', 'ff', u_ff(2, wPMa, 'dffe'));
acc_op('rx_pilot_ma', 'pilot_hHat', 'ff', u_ff(4, wHHat, 'dffe'));

acc_op('rx_pilot_ma', 'pilot_maAcc', 'adder', u_add(2, wPSym + 1, true));
acc_op('rx_pilot_ma', 'pilot_maAcc', 'mux', u_mux(4, 4, wPMa));
acc_op('rx_pilot_ma', 'pilot_sym', 'mux', u_mux(4, 2, wPSym));
add_fx_add('rx_pilot_ma', 'pilot_maAcc', 2, wPMa, fPMa, wPSym + 1, fPSym, wPMa, fPMa);
acc_op('rx_pilot_ma', 'pilot_hHat', 'quantiser', u_quant(2, wPMa, fPMa + 7, wHHat, fHHat));
acc_op('rx_pilot_ma', 'control', 'control', double(ctrls.rx_pilot_ma));

% 8. rx_mrc_deint
wWgt = nw(cfg, 'rake_weighted'); fWgt = nf(cfg, 'rake_weighted');
wMrc = nw(cfg, 'rake_mrc'); fMrc = nf(cfg, 'rake_mrc');
wRep = nw(cfg, 'rake_repAcc'); fRep = nf(cfg, 'rake_repAcc');
wSoft = nw(cfg, 'rake_soft'); fSoft = nf(cfg, 'rake_soft');

prodW = wHHat + wRSym; prodF = fHHat + fRSym;
accF = max([fMrc, fWgt, fRep, fSoft]);
accW = max([wMrc + accF - fMrc, wRep + accF - fRep, wWgt + accF - fWgt, wSoft + accF - fSoft]) + 1;

acc_op('rx_mrc_deint', 'rake_soft', 'storage', u_stor(384 * wSoft), 384 * wSoft);
acc_op('rx_mrc_deint', 'pilot_hHat', 'ff', u_ff(4, wHHat, 'dffe'));
acc_op('rx_mrc_deint', 'rake_sym', 'ff', u_ff(4, wRSym, 'dffe'));
acc_op('rx_mrc_deint', 'pilot_hHat', 'mux', u_mux(1, 4, wHHat));
acc_op('rx_mrc_deint', 'rake_sym', 'mux', u_mux(1, 4, wRSym));
acc_op('rx_mrc_deint', 'rake_weighted', 'multiplier', u_mul(1, wHHat, wRSym));
acc_op('rx_mrc_deint', 'rake_weighted', 'ff', u_ff(1, prodW, 'dffe'));
acc_op('rx_mrc_deint', 'rake_weighted', 'adder', u_add(1, prodW + 1, false));
acc_op('rx_mrc_deint', 'rake_weighted', 'quantiser', u_quant(1, prodW + 1, prodF, wWgt, fWgt));

acc_op('rx_mrc_deint', 'rake_mrc', 'ff', u_ff(1, wMrc, 'dffe'));
acc_op('rx_mrc_deint', 'rake_repAcc', 'ff', u_ff(1, wRep, 'dffe'));
acc_op('rx_mrc_deint', 'rake_mrc', 'mux', u_mux(2, 2, accW));
acc_op('rx_mrc_deint', 'rake_mrc', 'adder', u_add(1, accW, false));
acc_op('rx_mrc_deint', 'rake_mrc', 'quantiser', u_quant(1, accW, accF, wMrc, fMrc));
acc_op('rx_mrc_deint', 'rake_repAcc', 'quantiser', u_quant(1, accW, accF, wRep, fRep));
acc_op('rx_mrc_deint', 'rake_soft', 'quantiser', u_quant(1, wMrc, fMrc, wSoft, fSoft));
acc_op('rx_mrc_deint', 'rake_soft', 'quantiser', u_quant(1, wRep, fRep, wSoft, fSoft));
acc_op('rx_mrc_deint', 'rake_soft', 'mux', u_mux(1, 2, wSoft));
acc_op('rx_mrc_deint', 'control', 'control', double(ctrls.rx_mrc_deint));

% 9. rx_viterbi
vit = cfg.vit;
vq = double(vit.q); vsh = double(vit.shift);
vbw = double(vit.branchWidth); vmw = double(vit.metricWidth);
if isfield(vit, 'depth') && ~isempty(vit.depth), vdepth = min(192, double(vit.depth)); else, vdepth = 192; end
pathSumW = max(vbw, vmw) + 1;
softFrac = fSoft - vsh;
if softFrac < 0, sfIn = softFrac; else, sfIn = 0; end

acc_op('rx_viterbi', 'vit_soft', 'storage', u_stor(384 * vq), 384 * vq);
acc_op('rx_viterbi', 'vit_branch', 'storage', u_stor(4 * vbw), 4 * vbw);
acc_op('rx_viterbi', 'vit_path', 'storage', u_stor(512 * (vmw + 1)), 512 * (vmw + 1));
acc_op('rx_viterbi', 'vit_depth', 'storage', u_stor(256 * vdepth), 256 * vdepth);
acc_op('rx_viterbi', 'control', 'storage', u_stor(192), 192);

acc_op('rx_viterbi', 'vit_soft', 'adder', u_add(1, wSoft + 1, true));
acc_op('rx_viterbi', 'vit_soft', 'quantiser', u_quant(1, wSoft + 1, sfIn, vq, 0));
acc_op('rx_viterbi', 'vit_branch', 'adder', u_add(1, vbw, false));
acc_op('rx_viterbi', 'vit_path', 'adder', u_add(2, pathSumW, false));
acc_op('rx_viterbi', 'vit_path', 'adder', u_add(1, vmw, false));
acc_op('rx_viterbi', 'vit_path', 'comparator', u_cmp(2, vmw));
acc_op('rx_viterbi', 'vit_path', 'mux', u_mux(3, 2, vmw));
acc_op('rx_viterbi', 'vit_path', 'ff', u_ff(1, vmw, 'dffe'));
acc_op('rx_viterbi', 'control', 'control', double(ctrls.rx_viterbi));

% 10. rx_top_control
acc_op('rx_top_control', 'control', 'control', double(ctrls.rx_top_control));

% Assemble totals
totLogic = 0; totStor = 0; totBits = 0;
for k = 1:numel(mods)
    m = mods{k};
    totLogic = totLogic + perMod.(m).logicArea;
    totStor  = totStor  + perMod.(m).storageArea;
    totBits  = totBits  + perMod.(m).inferredMemBits;
end
if isfield(cfg, 'name'), nm = cfg.name; else, nm = 'custom'; end

out = struct( ...
    'name', nm, ...
    'logicArea', round(totLogic, 2), ...
    'inferredMemBits', totBits, ...
    'storageArea', round(totStor, 2), ...
    'totalArea', round(totLogic + totStor, 2), ...
    'perModule', perMod, ...
    'perDeviceClass', byCls, ...
    'perNode', byNode);
end

function w = nw(cfg, key)
w = double(cfg.nodes.(key)(1));
end

function f = nf(cfg, key)
f = double(cfg.nodes.(key)(2));
end

function we = weff(cfg, src, dst)
iSrc = nw(cfg, src) - nf(cfg, src) - 1;
iDst = nw(cfg, dst) - nf(cfg, dst) - 1;
we = max(2, 1 + min(iSrc, iDst) + min(nf(cfg, src), nf(cfg, dst)));
end
