function res = link_area_model(widthTable, modelPath)
%LINK_AREA_MODEL Calibrated sky130 area cost function for the streaming CDMA receiver (H2).
%   res = link_area_model(widthTable)
%   widthTable: JSON file path (char/string) or decoded width-table struct.
%   Returns struct with fields:
%     logicArea        - sky130 standard-cell logic area (um^2, excluding $mem_v2 RAMs)
%     inferredMemBits  - total inferred RAM bits across all modules
%     storageArea      - FF-equivalent storage area (um^2) = inferredMemBits * storageUm2PerBit
%     totalArea        - logicArea + storageArea (um^2)
%     perModule        - struct of per-module {logicArea, inferredMemBits, storageArea, totalArea}

costDir = fileparts(mfilename('fullpath'));
if nargin < 2 || isempty(modelPath)
    modelPath = fullfile(costDir, 'area_model.json');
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
um2PerBit = double(model.storage_um2_per_bit);

mods = fieldnames(model.modules);
perMod = struct();
totalLogic = 0;
totalMemBits = 0;

for k = 1:numel(mods)
    m = mods{k};
    entry = model.modules.(m);
    vec = module_features(m, cfg);
    c = double(entry.coeffs(:));
    logic = max(0, sum(c .* vec(:)));
    mbits = module_mem_bits(m, cfg);
    sArea = mbits * um2PerBit;
    perMod.(m) = struct( ...
        'logicArea', logic, ...
        'inferredMemBits', mbits, ...
        'storageArea', sArea, ...
        'totalArea', logic + sArea);
    totalLogic = totalLogic + logic;
    totalMemBits = totalMemBits + mbits;
end

totalStorage = totalMemBits * um2PerBit;
res = struct( ...
    'logicArea', totalLogic, ...
    'inferredMemBits', totalMemBits, ...
    'storageArea', totalStorage, ...
    'totalArea', totalLogic + totalStorage, ...
    'storageUm2PerBit', um2PerBit, ...
    'perModule', perMod);
end

function w = nw(cfg, key)
w = double(cfg.nodes.(key)(1));
end

function f = nf(cfg, key)
f = double(cfg.nodes.(key)(2));
end

function ib = ni(cfg, key)
ib = nw(cfg, key) - nf(cfg, key) - 1;
end

function we = w_eff_chain(cfg, src, dst)
we = 1 + min(ni(cfg, src), ni(cfg, dst)) + min(nf(cfg, src), nf(cfg, dst));
end

function vec = module_features(m, cfg)
vit = cfg.vit;
switch m
    case 'rx_pn_gen'
        vec = 1;
    case 'rx_agc'
        wAdc    = nw(cfg, 'adc_out');
        wDet    = nw(cfg, 'agc_detector');
        wDetEff = w_eff_chain(cfg, 'adc_out', 'agc_detector');
        wSq     = nw(cfg, 'agc_sq');
        wAcc    = nw(cfg, 'agc_acc');
        dfSqAcc = abs(nf(cfg, 'agc_sq') - nf(cfg, 'agc_acc'));
        vec = [1, wAdc, wDet, wDetEff, wDetEff^2, wSq, wAcc, dfSqAcc];
    case 'rx_mf'
        wAdc     = nw(cfg, 'adc_out');
        wIn      = nw(cfg, 'mf_input');
        wInEff   = w_eff_chain(cfg, 'adc_out', 'mf_input');
        wCoefEff = 1 + nf(cfg, 'mf_coef');
        wProd    = nw(cfg, 'mf_product');
        wAcc     = nw(cfg, 'mf_acc');
        wOut     = nw(cfg, 'mf_out');
        dfPa     = abs(nf(cfg, 'mf_product') - nf(cfg, 'mf_acc'));
        vec = [1, wAdc, wIn, wInEff, wCoefEff, wInEff * wCoefEff, wProd, wAcc, wOut, dfPa];
    case 'rx_delay_buf'
        vec = [1, nw(cfg, 'mf_out')];
    case 'rx_searcher'
        wMf    = nw(cfg, 'mf_out');
        wInEff = w_eff_chain(cfg, 'mf_out', 'search_input');
        wDes   = nw(cfg, 'search_despread');
        wCoh   = nw(cfg, 'search_cohAcc');
        wScl   = nw(cfg, 'search_cohScaled');
        wSq    = nw(cfg, 'search_sq');
        wInst  = nw(cfg, 'search_instEnergy');
        wDiff  = nw(cfg, 'search_iirDiff');
        wStep  = nw(cfg, 'search_iirStep');
        wAvg   = nw(cfg, 'search_avgEnergy');
        wFlr   = nw(cfg, 'search_floorSum');
        vec = [1, wMf, wInEff, wDes, wCoh, wScl, wScl^2, wSq, wInst, wDiff, wStep, wAvg, wFlr];
    case 'rx_fingers'
        wMf    = nw(cfg, 'mf_out');
        wInEff = w_eff_chain(cfg, 'mf_out', 'finger_input');
        wDes   = nw(cfg, 'finger_despread');
        wPacc  = nw(cfg, 'pilot_acc');
        wPsh   = nw(cfg, 'pilot_shift');
        wPcEff = 1 + nf(cfg, 'pilot_scaleCoef');
        wPsym  = nw(cfg, 'pilot_sym');
        wRacc  = nw(cfg, 'rake_acc');
        wRsh   = nw(cfg, 'rake_shift');
        wRcEff = 2 + nf(cfg, 'rake_scaleCoef');
        wRsym  = nw(cfg, 'rake_sym');
        vec = [1, wMf, wInEff, wDes, wPacc, wPsh, wPcEff, wPsym, wRacc, wRsh, wRcEff, wRsym, ...
            max(wPsh, wRsh) * max(wPcEff, wRcEff)];
    case 'rx_pilot_ma'
        dfMa = abs(nf(cfg, 'pilot_sym') - nf(cfg, 'pilot_maAcc'));
        vec = [1, nw(cfg, 'pilot_sym'), nw(cfg, 'pilot_maAcc'), nw(cfg, 'pilot_hHat'), nw(cfg, 'rake_sym'), dfMa];
    case 'rx_mrc_deint'
        wHhat = nw(cfg, 'pilot_hHat');
        wRsym = nw(cfg, 'rake_sym');
        vec = [1, wHhat, wRsym, wHhat * wRsym, nw(cfg, 'rake_weighted'), ...
            nw(cfg, 'rake_mrc'), nw(cfg, 'rake_repAcc'), nw(cfg, 'rake_soft'), double(vit.q)];
    case 'rx_viterbi'
        depth = 192;
        if isfield(vit, 'depth') && ~isempty(vit.depth), depth = double(vit.depth); end
        vec = [1, double(vit.q), double(vit.branchWidth), double(vit.metricWidth), depth];
    otherwise
        error('Unknown module: %s', m);
end
end

function bits = module_mem_bits(m, cfg)
vit = cfg.vit;
switch m
    case 'rx_delay_buf'
        bits = 96 * 2 * nw(cfg, 'mf_out');
    case 'rx_searcher'
        bits = 64 * (2 * nw(cfg, 'search_cohAcc') + nw(cfg, 'search_instEnergy') + nw(cfg, 'search_avgEnergy'));
    case 'rx_pilot_ma'
        bits = 254 * (2 * nw(cfg, 'pilot_sym') + 17) + 126 * (2 * nw(cfg, 'rake_sym') + 1);
    case 'rx_mrc_deint'
        bits = 384 * nw(cfg, 'rake_soft');
    case 'rx_viterbi'
        depth = 192;
        if isfield(vit, 'depth') && ~isempty(vit.depth), depth = double(vit.depth); end
        bits = 4 * double(vit.branchWidth) + 192 + 512 * (double(vit.metricWidth) + 1) ...
            + 256 * depth + 384 * double(vit.q);
    otherwise
        bits = 0;
end
end
