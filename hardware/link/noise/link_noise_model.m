function res = link_noise_model(widthTable, paramsPath)
%LINK_NOISE_MODEL Theory-based quantisation-noise and Eb/N0 loss model for the CDMA receiver.
%
% Identical outputs to hardware/link/noise/link_noise_model.py.
% Usage:
%   res = link_noise_model('hardware/link/widths/wide_f1.json');
%   res = link_noise_model(widthStruct);

persistent cachedParams cachedPath;

noiseDir = fileparts(mfilename('fullpath'));
if nargin < 2 || isempty(paramsPath)
    paramsPath = fullfile(noiseDir, 'noise_model_params.json');
end

if ischar(widthTable) || isstring(widthTable)
    try
        cfg = jsondecode(fileread(char(widthTable)));
    catch
        res = invalid_result('custom', {'invalid_config:table'});
        return;
    end
else
    cfg = widthTable;
end

if isempty(cachedParams) || ~strcmp(cachedPath, char(paramsPath))
    p = jsondecode(fileread(char(paramsPath)));
    requiredChecks = {'validated_node_ranges', 'validated_scalar_ranges', ...
        'datapath_clip_rails', 'search_saturation_profiles'};
    missingChecks = requiredChecks(~isfield(p, requiredChecks));
    if ~isempty(missingChecks)
        defaults = jsondecode(fileread(fullfile(noiseDir, 'noise_model_params.json')));
        for k = 1:numel(missingChecks)
            field = missingChecks{k};
            p.(field) = defaults.(field);
        end
    end
    half = p.is95_half_taps(:).';
    fullTaps = [half, fliplr(half)];
    fullTaps = fullTaps / sqrt(sum(fullTaps.^2));
    p.taps = fullTaps;
    p0 = conv(fullTaps, fullTaps);
    isiIdx = [48-44:4:48-4, 48+4:4:48+44];
    p.isiIdx = isiIdx;
    p.isi0 = sum((p0(isiIdx) / p0(48)).^2);
    p.logBer = log(p.awgn_ber_curve.ber(:).');
    p.qsQuadrature = qs_quadrature(p);
    p.taps2 = fullTaps.^2;
    cachedParams = p;
    cachedPath = char(paramsPath);
end
params = cachedParams;

linearNodes = { ...
    'adc.out', 'mf.input', 'mf.product', 'mf.acc', 'mf.out', ...
    'finger.input', 'finger.despread', ...
    'rake.acc', 'rake.shift', 'rake.sym', ...
    'pilot.acc', 'pilot.shift', 'pilot.sym', 'pilot.maAcc', 'pilot.hHat', ...
    'rake.weighted', 'rake.mrc', 'rake.soft' ...
};

linearFields = strrep(linearNodes, '.', '_');
clipFields = {'mf_input', 'mf_product', 'mf_acc', 'mf_out', ...
    'finger_input', 'finger_despread', 'rake_acc', 'rake_shift', ...
    'rake_sym', 'pilot_acc', 'pilot_shift', 'pilot_sym', ...
    'pilot_maAcc', 'pilot_hHat', 'rake_weighted', 'rake_mrc', 'rake_soft'};
[~, clipToLinear] = ismember(clipFields, linearFields);

allNodes = { ...
    'adc.out', 'agc.detector', 'agc.sq', 'agc.acc', 'agc.threshLo', 'agc.threshHi', ...
    'mf.input', 'mf.coef', 'mf.product', 'mf.acc', 'mf.out', ...
    'search.input', 'search.despread', 'search.cohAcc', 'search.cohScaled', ...
    'search.sq', 'search.instEnergy', 'search.iirDiff', 'search.iirStep', ...
    'search.avgEnergy', 'search.floorSum', ...
    'finger.input', 'finger.despread', ...
    'pilot.acc', 'pilot.shift', 'pilot.scaleCoef', 'pilot.sym', 'pilot.maAcc', 'pilot.hHat', ...
    'rake.acc', 'rake.shift', 'rake.scaleCoef', 'rake.sym', ...
    'rake.weighted', 'rake.mrc', 'rake.repAcc', 'rake.soft' ...
};

if ~isstruct(cfg) || ~isscalar(cfg)
    res = invalid_result('custom', {'invalid_config:table'});
    return;
end
tName = field_or(cfg, 'name', 'custom');
if ~(ischar(tName) || isstring(tName) && isscalar(tName)), tName = 'custom'; end
[parseable, warnings, pTarget, depthVit] = configuration_checks(cfg, params, allNodes);
if ~parseable
    res = invalid_result(tName, warnings);
    return;
end
nodes = cfg.nodes;
formats = struct();
for k = 1:numel(allNodes)
    name = allNodes{k};
    [~, fraction, ceiling] = get_wf(nodes, name);
    formats.(strrep(name, '.', '_')) = [fraction, ceiling];
end
vit = cfg.vit;
op = params.operating_points;
cal = params.calibration;
phy = params.phy;

[wAdc, fAdc] = get_wf(nodes, 'adc.out');
[alphaB, sigD2Adc, sigX2Adc, adcOk] = bussgang_adc(wAdc, fAdc, pTarget);
adcState = struct('alphaB', alphaB, 'sigD2', sigD2Adc, 'sigX2', sigX2Adc, ...
    'ok', adcOk, 'targetPower', pTarget);

[wMc, fMc] = get_wf(nodes, 'mf.coef');
[mmDb, dIsi] = mf_coef_loss(wMc, fMc, params);
mfState = struct('mmDb', mmDb, 'dIsi', dIsi);

Ap = 10^(phy.pilot_amp_db / 20);
invSqrt2 = 1 / sqrt(2);
cPilIdeal = invSqrt2 / Ap;
cRkIdeal = invSqrt2 / phy.traffic_amp;
[wPc, fPc] = get_wf(nodes, 'pilot.scaleCoef');
[wRc, fRc] = get_wf(nodes, 'rake.scaleCoef');
cPilQ = fx_quant_val(cPilIdeal, wPc, fPc);
cRkQ = fx_quant_val(cRkIdeal, wRc, fRc);
scaleRatio = (cPilQ / cPilIdeal) * (cRkQ / cRkIdeal);

[constantPeaks, constantFlags, staticWarnings] = static_limits(nodes, params, pTarget, cPilIdeal, cRkIdeal);
warnings = [warnings, staticWarnings, repetition_warnings(nodes)];
structFeasible = isempty(warnings);
scenarioNames = {'awgn_9600', 'qs_2_7', 'qs_2_7p5'};
[clipOk, clipWarnings] = datapath_coverage(nodes, params.datapath_clip_rails, pTarget, scenarioNames);
warnings = [warnings, clipWarnings];
if ~adcOk
    structFeasible = false;
    warnings{end+1} = 'adc.out: targetPower exceeds ADC full-scale capacity';
end
if scaleRatio <= 0.1
    structFeasible = false;
    warnings{end+1} = 'scaleCoef: pilot.scaleCoef or rake.scaleCoef quantized to near zero';
end

qVit = double(vit.q);
bwVit = double(vit.branchWidth);
mwVit = double(vit.metricWidth);
branchWidthExact = qVit + 1;
% Eight stages bound the normalized spread. The ACS adds one more branch.
metricWidthExact = ceil(log2(18 * (2^qVit - 1) + 1));
metricCell = sprintf('q%d_s%d', qVit, double(vit.shift));
metricWidthObserved = 0;
metricWidthBound = metricWidthExact;
if isfield(cal, 'vit_metric_width_observed') && isfield(cal.vit_metric_width_observed, metricCell)
    metricWidthObserved = double(cal.vit_metric_width_observed.(metricCell));
    metricWidthBound = metricWidthObserved;
end
if bwVit < qVit + 1
    structFeasible = false;
    warnings{end+1} = sprintf('vit.branchWidth (%d) < vit.q + 1 (%d)', bwVit, qVit + 1);
end
mwLossDb = 0.0;
if mwVit < metricWidthBound
    structFeasible = false;
    warnings{end+1} = sprintf('vit.metricWidth (%d) below required bound %d', mwVit, metricWidthBound);
end
[~, fPma] = get_wf(nodes, 'pilot.maAcc');
[~, fPsym] = get_wf(nodes, 'pilot.sym');
if fPma < fPsym
    warnings{end+1} = 'pilot.maAcc F < pilot.sym F: running accumulator drift';
end
pilotQsEstimate = 'nominal';
if fPsym <= 1
    pilotQsEstimate = 'deep_dead_zone';
    structFeasible = false;
    warnings{end+1} = 'pilot_dead_zone:pilot.sym';
elseif fPsym == 2
    pilotQsEstimate = 'conservative_upper_estimate';
end

% Decision-block bounds check
decFeasible = true;
tightSearch = true;
dbFields = fieldnames(params.decision_bounds);
for k = 1:numel(dbFields)
    fn = dbFields{k};
    nd = strrep(fn, '_', '.');
    bnd = params.decision_bounds.(fn);
    [wN, fN] = get_wf(nodes, nd);
    iN = wN - fN - 1;
    if fN < bnd.min_F
        decFeasible = false;
        warnings{end+1} = ['outside_validated_range:fraction:', nd]; %#ok<AGROW>
    end
    if startsWith(nd, 'search.') && (iN < bnd.min_I || fN ~= bnd.min_F)
        tightSearch = false;
    end
end

[awgnMargins, awgnFlags] = calc_margins(nodes, params, allNodes, 'awgn_9600', pTarget, constantPeaks, constantFlags);
[qsMargins, qsFlags] = calc_margins(nodes, params, allNodes, 'qs_2_7', pTarget, constantPeaks, constantFlags);
[searchOk, searchBounds] = search_saturation(nodes, params, pTarget, awgnFlags, qsFlags);
if ~searchOk
    warnings{end+1} = 'outside_validated_range:search.saturation';
end
decisionOk = decFeasible && searchOk;

% --- 1. AWGN 9600 ---
ptAwgn = eval_channel_point(formats, vit, params, 1.0, 1, op.awgn_9600_ebno_db, adcState, mfState, scaleRatio, linearFields, clipFields);
depthAwgnDb = interp_vit_depth(depthVit, false, params);
awgnTot = ptAwgn.lossDb + depthAwgnDb + mwLossDb + searchBounds(1);

awgnNodeValues = round(10 * log10(1 + ptAwgn.perNodeVar / ptAwgn.sigN2), 5);
awgnPerNode = cell2struct(num2cell(awgnNodeValues), linearFields, 2);
awgnPerNode.mf_coef = round(ptAwgn.mfCoefDb, 5);
awgnPerNode.vit_soft = round(ptAwgn.vitSoftDb, 5);
awgnPerNode.vit_depth = round(depthAwgnDb, 5);
awgnPerNode.vit_metricWidth = round(mwLossDb, 5);
awgnPerNode.search_lock = round(searchBounds(1), 5);

awgnFeas = structFeasible && decisionOk && ptAwgn.feasible && clipOk(1);
awgnSat = struct();
if ~isempty(ptAwgn.satProb)
    awgnSat = cell2struct(num2cell(round(ptAwgn.satProb, 6)), clipFields, 2);
end

scenarios = struct();
scenarios.awgn_9600 = struct( ...
    'total_loss_db', round(awgnTot, 5), ...
    'linear_loss_db', round(ptAwgn.linDb, 5), ...
    'nonlin_loss_db', round(ptAwgn.nonlinDb + depthAwgnDb + mwLossDb + searchBounds(1), 5), ...
    'sat_loss_db', round(ptAwgn.satDb, 5), ...
    'feasible', awgnFeas, ...
    'per_node_db', awgnPerNode, ...
    'sat_prob', awgnSat, ...
    'sat_margin_bits', awgnMargins, ...
    'sat_flags', awgnFlags);

% --- 2 & 3. QS [2, 7] and QS [2, 7.5] ---
depthQsDb = interp_vit_depth(depthVit, true, params);

for qi = 2:3
    sName = scenarioNames{qi};
    eb0 = op.([sName '_ebno_db']);
    dOff = op.([sName '_offset_db']);
    quadrature = params.qsQuadrature.(sName);
    points = quadrature.points;
    cdfLo = quadrature.lowerMass;
    berFloat = 0.5 * cdfLo;
    berFx = 0.5 * cdfLo;
    berLin = 0.5 * cdfLo;
    berSat = 0.5 * cdfLo;
    sensSum = 0.0;
    nodeSens = zeros(1, numel(linearFields));
    clipMax = zeros(1, numel(clipFields));
    mfSensitivity = 0.0;
    vitSensitivity = 0.0;

    for gi = 1:size(points, 1)
        gDb = points(gi, 1);
        gLin = points(gi, 2);
        wPt = points(gi, 3);
        berFloat = berFloat + wPt * interp_awgn_ber(gDb - dOff, params);

        pt = eval_channel_point(formats, vit, params, gLin, 2, eb0, adcState, mfState, scaleRatio, linearFields, clipFields);
        lossPt = pt.lossDb + depthQsDb + mwLossDb;
        berFx = berFx + wPt * interp_awgn_ber(gDb - dOff - lossPt, params);
        berLin = berLin + wPt * interp_awgn_ber(gDb - dOff - pt.linDb, params);
        berSat = berSat + wPt * interp_awgn_ber(gDb - dOff - pt.satDb, params);

        bM = interp_awgn_ber(gDb - dOff - 0.1, params);
        bP = interp_awgn_ber(gDb - dOff + 0.1, params);
        sWt = wPt * max(0.0, (bM - bP) / 0.2);
        sensSum = sensSum + sWt;
        nodeSens = nodeSens + sWt * (10 * log10(1 + pt.perNodeVar / pt.sigN2));
        mfSensitivity = mfSensitivity + sWt * pt.mfCoefDb;
        vitSensitivity = vitSensitivity + sWt * pt.vitSoftDb;
        if ~isempty(pt.satProb)
            clipMax = max(clipMax, pt.satProb);
        end
    end

    slopeQs = op.qs_slope_per_db;
    searchLossDb = 0.0;
    if tightSearch && strcmp(sName, 'qs_2_7') && isfield(cal, 'search_tight_qs27_ber_ratio')
        % The narrow Searcher changes finger assignments in borderline calls.
        searchBer = berFloat * cal.search_tight_qs27_ber_ratio;
        searchLossDb = log1p(searchBer / max(berFx, 1e-12)) / slopeQs;
        berFx = berFx + searchBer;
    end
    searchLossDb = searchLossDb + searchBounds(qi);
    totQsDb = max(0.0, log(max(berFx, 1e-12) / max(berFloat, 1e-12)) / slopeQs) + searchBounds(qi);
    linQsDb = max(0.0, log(max(berLin, 1e-12) / max(berFloat, 1e-12)) / slopeQs);
    satQsDb = max(0.0, log(max(berSat, 1e-12) / max(berFloat, 1e-12)) / slopeQs);
    nonlinQsDb = max(0.0, totQsDb - linQsDb - satQsDb);

    denom = max(sensSum, 1e-12);
    perNodeQs = cell2struct(num2cell(round(nodeSens / denom, 5)), linearFields, 2);
    perNodeQs.mf_coef = round(mfSensitivity / denom, 5);
    perNodeQs.vit_soft = round(vitSensitivity / denom, 5);
    perNodeQs.vit_depth = round(depthQsDb, 5);
    perNodeQs.vit_metricWidth = round(mwLossDb, 5);
    perNodeQs.search_lock = round(searchLossDb, 5);

    qsFeas = structFeasible && decisionOk && adcOk && clipOk(qi);
    qsClipValues = zeros(1, numel(linearFields));
    qsClipValues(clipToLinear) = clipMax;
    qsSat = cell2struct(num2cell(round(qsClipValues, 6)), linearFields, 2);

    scenarios.(sName) = struct( ...
        'total_loss_db', round(totQsDb, 5), ...
        'linear_loss_db', round(linQsDb, 5), ...
        'nonlin_loss_db', round(nonlinQsDb, 5), ...
        'sat_loss_db', round(satQsDb, 5), ...
        'feasible', qsFeas, ...
        'per_node_db', perNodeQs, ...
        'sat_prob', qsSat, ...
        'sat_margin_bits', qsMargins, ...
        'sat_flags', qsFlags);
end

maxLoss = max([scenarios.awgn_9600.total_loss_db, scenarios.qs_2_7.total_loss_db, scenarios.qs_2_7p5.total_loss_db]);
allFeas = scenarios.awgn_9600.feasible && scenarios.qs_2_7.feasible && scenarios.qs_2_7p5.feasible;
res = struct( ...
    'name', tName, ...
    'max_loss_db', round(maxLoss, 5), ...
    'feasible', allFeas, ...
    'pilot_sym_qs_estimate', pilotQsEstimate, ...
    'vit_branch_width_exact', branchWidthExact, ...
    'vit_metric_width_exact', metricWidthExact, ...
    'vit_metric_width_observed', metricWidthObserved, ...
    'vit_metric_width_bound', metricWidthBound, ...
    'scenarios', scenarios, ...
    'warnings', {warnings});
end

function result = qs_quadrature(params)
step = 14 / 23;
edges = [-9 + ((0:24) - 0.5) * step, 6.5, 8, 10, 12, 14, 16, 18, 20, 22, 25, inf];
centers = (edges(1:end-1) + edges(2:end)) / 2;
centers(end) = edges(end-1) + 1;
p = params.phy.qs_path_powers / sum(params.phy.qs_path_powers);
for name = {'qs_2_7', 'qs_2_7p5'}
    scenario = name{1};
    ebno = params.operating_points.([scenario '_ebno_db']);
    g = 10.^((edges - ebno) / 10);
    tail = (p(1)*exp(-g/p(1)) - p(2)*exp(-g/p(2))) / (p(1)-p(2));
    gain = 10.^((centers - ebno) / 10);
    result.(scenario) = struct('lowerMass', 1-tail(1), ...
        'points', [centers(:), gain(:), -diff(tail(:))]);
end
end

function ok = in_interval(value, limits)
ok = isnumeric(value) && isscalar(value) && isreal(value) && isfinite(value) ...
    && limits(1) <= value && value <= limits(2);
end

function ok = valid_integer(value, limits)
ok = in_interval(value, limits) && value == fix(value);
end

function ok = valid_width(value)
ok = isnumeric(value) && isreal(value) && isvector(value) && numel(value) == 2 ...
    && valid_integer(value(1), [1, 53]) && valid_integer(value(2), [0, 52]);
end

function value = field_or(record, field, default)
if isfield(record, field)
    value = record.(field);
else
    value = default;
end
end

function res = invalid_result(name, warnings)
scenario = struct('total_loss_db', 30.0, 'linear_loss_db', 0.0, ...
    'nonlin_loss_db', 0.0, 'sat_loss_db', 0.0, 'feasible', false, ...
    'per_node_db', struct(), 'sat_prob', struct(), ...
    'sat_margin_bits', struct(), 'sat_flags', struct());
scenarios = struct('awgn_9600', scenario, 'qs_2_7', scenario, 'qs_2_7p5', scenario);
res = struct('name', name, 'max_loss_db', 30.0, 'feasible', false, ...
    'pilot_sym_qs_estimate', 'unavailable', 'vit_branch_width_exact', 0, ...
    'vit_metric_width_exact', 0, 'vit_metric_width_observed', 0, ...
    'vit_metric_width_bound', 0, 'scenarios', scenarios, 'warnings', {warnings});
end

function [parseable, warnings, pTarget, depth] = configuration_checks(cfg, params, allNodes)
warnings = {};
pTarget = 0;
depth = 0;
parseable = false;
nodes = field_or(cfg, 'nodes', []);
vit = field_or(cfg, 'vit', []);
agc = field_or(cfg, 'agc', struct());
sections = {'nodes', nodes; 'vit', vit; 'agc', agc};
for k = 1:size(sections, 1)
    if ~isstruct(sections{k, 2}) || ~isscalar(sections{k, 2})
        warnings{end+1} = ['invalid_config:', sections{k, 1}]; %#ok<AGROW>
    end
end
if ~isempty(warnings), return; end

nodeFields = strrep(allNodes, '.', '_');
nodeValid = false(size(nodeFields));
for k = 1:numel(nodeFields)
    nodeValid(k) = valid_width(field_or(nodes, nodeFields{k}, []));
    if ~nodeValid(k)
        warnings{end+1} = ['invalid_width:', allNodes{k}]; %#ok<AGROW>
    end
end
extras = setdiff(fieldnames(nodes), nodeFields);
if any(cellfun(@(field) ~valid_width(nodes.(field)), extras))
    warnings{end+1} = 'invalid_width:extra_node';
end

pTarget = field_or(agc, 'targetPower', 1);
depth = field_or(vit, 'depth', 192);
if isnumeric(depth) && isempty(depth), depth = 192; end
values = struct();
values.agc_targetPower = pTarget;
values.agc_stepDb = field_or(agc, 'stepDb', 0.5);
values.agc_blockSamples = field_or(agc, 'blockSamples', 1024);
values.agc_minGainDb = field_or(agc, 'minGainDb', -24);
values.agc_maxGainDb = field_or(agc, 'maxGainDb', 24);
values.vit_q = field_or(vit, 'q', []);
values.vit_shift = field_or(vit, 'shift', []);
values.vit_branchWidth = field_or(vit, 'branchWidth', []);
values.vit_metricWidth = field_or(vit, 'metricWidth', []);
values.vit_depth = depth;
values.vit_scale = field_or(vit, 'scale', 1);
vitLimits = {'vit_q', [2, 13]; 'vit_shift', [-52, 52]; ...
    'vit_branchWidth', [1, 53]; 'vit_metricWidth', [2, 40]; 'vit_depth', [1, Inf]};
for k = 1:size(vitLimits, 1)
    key = vitLimits{k, 1};
    if ~valid_integer(values.(key), vitLimits{k, 2})
        warnings{end+1} = ['invalid_config:', strrep(key, '_', '.')]; %#ok<AGROW>
    end
end
if ~in_interval(pTarget, [0, 2^104]) || pTarget == 0
    warnings{end+1} = 'invalid_config:agc.targetPower';
end
parseable = isempty(warnings);

scalarRanges = params.validated_scalar_ranges;
fields = fieldnames(scalarRanges);
for k = 1:numel(fields)
    key = fields{k};
    if ~in_interval(values.(key), scalarRanges.(key))
        warnings{end+1} = ['outside_validated_range:', strrep(key, '_', '.')]; %#ok<AGROW>
    end
end
nodeRanges = params.validated_node_ranges;
fields = fieldnames(nodeRanges);
for k = 1:numel(fields)
    key = fields{k};
    inside = false;
    if nodeValid(strcmp(nodeFields, key))
        wf = nodes.(key);
        limits = nodeRanges.(key);
        inside = in_interval(wf(1), limits.W) && in_interval(wf(2), limits.F) ...
            && in_interval(wf(1) - wf(2) - 1, limits.I);
    end
    if ~inside
        warnings{end+1} = ['outside_validated_range:', strrep(key, '_', '.')]; %#ok<AGROW>
    end
end
normalization = field_or(vit, 'normalization', 'minimum');
if ~(ischar(normalization) || isstring(normalization) && isscalar(normalization)) ...
        || ~strcmp(normalization, 'minimum')
    warnings{end+1} = 'outside_validated_range:vit.normalization';
end
if parseable && (nodes.agc_acc(2) ~= nodes.agc_threshLo(2) ...
        || nodes.agc_acc(2) ~= nodes.agc_threshHi(2))
    warnings{end+1} = 'hardware_mismatch:agc.threshold_binary_point';
end
end

function [peaks, flags, warnings] = static_limits(nodes, params, pTarget, cPil, cRake)
blockPower = 1024 * pTarget;
stepDb = 0.5;
lo = blockPower * 10^(-stepDb / 20);
hi = blockPower * 10^(stepDb / 20);
cHalfRate = (1 / sqrt(2)) / (params.phy.traffic_amp / sqrt(2));
constants = {'agc.threshLo', lo; 'agc.threshHi', hi; 'mf.coef', params.taps; ...
    'pilot.scaleCoef', cPil; 'rake.scaleCoef', [cRake, cHalfRate, 2 * cRake]};
peaks = struct();
flags = struct();
warnings = {};
thresholds = zeros(1, 2);
for k = 1:size(constants, 1)
    name = constants{k, 1};
    field = strrep(name, '.', '_');
    values = constants{k, 2};
    [w, f] = get_wf(nodes, name);
    rail = 2^(w - 1);
    codes = rounded_code(values, f);
    peaks.(field) = max(abs(values));
    flags.(field) = any(codes < -rail | codes >= rail);
    if flags.(field)
        warnings{end+1} = ['static_saturation:', name]; %#ok<AGROW>
    end
    if ~any(codes) || (strcmp(name, 'rake.scaleCoef') && any(codes == 0))
        warnings{end+1} = ['zero_constant:', name]; %#ok<AGROW>
    end
    if k <= 2
        thresholds(k) = pow2(min(codes(1), rail - 1), -f);
    end
end
if thresholds(1) >= thresholds(2)
    warnings{end+1} = 'agc_thresholds_collapsed';
end
[w, f] = get_wf(nodes, 'agc.acc');
highCode = rounded_code(hi, f);
if highCode >= 2^(w - 1) - 1
    flags.agc_acc = true;
    warnings{end+1} = 'agc_threshold_unreachable:agc.acc';
end

% Bound the largest energy reachable through the ADC and power detector.
[adcW, adcF] = get_wf(nodes, 'adc.out');
adcRail = 2^(adcW - 1);
[detW, detF, detRail] = get_wf(nodes, 'agc.detector');
neg = fx_quant_val(pow2(-adcRail, -adcF), detW, detF);
pos = fx_quant_val(pow2(adcRail - 1, -adcF), detW, detF);
maxPower = 2 * max(abs([neg, pos]))^2;
[sqW, sqF, sqRail] = get_wf(nodes, 'agc.sq');
maxSquareOutput = fx_quant_val(maxPower, sqW, sqF);
detRailPower = fx_quant_val(detRail^2, sqW, sqF);
if rounded_code(detRailPower, f) <= highCode || 1024 * rounded_code(maxPower, f) < highCode
    warnings{end+1} = 'agc_threshold_unreachable:agc.detector';
end
if rounded_code(sqRail, f) <= highCode || 1024 * rounded_code(maxSquareOutput, f) < highCode
    warnings{end+1} = 'agc_threshold_unreachable:agc.sq';
end
end

function warnings = repetition_warnings(nodes)
warnings = {};
[wRep, fRep] = get_wf(nodes, 'rake.repAcc');
[wSoft, fSoft] = get_wf(nodes, 'rake.soft');
if fRep < fSoft
    warnings{end+1} = 'rate_only_precision:rake.repAcc';
end
if wRep - fRep < wSoft - fSoft
    warnings{end+1} = 'rate_only_headroom:rake.repAcc';
end
end

function normalized = normalized_rail(nodes, field, target)
powerFields = {'agc_sq', 'agc_acc', 'agc_threshLo', 'agc_threshHi', ...
    'search_sq', 'search_instEnergy', 'search_iirDiff', 'search_iirStep', ...
    'search_avgEnergy', 'search_floorSum', 'rake_weighted', 'rake_mrc', ...
    'rake_repAcc', 'rake_soft'};
[~, ~, rail] = get_wf(nodes, strrep(field, '_', '.'));
if any(strcmp(field, powerFields))
    normalized = rail / target;
else
    normalized = rail / sqrt(target);
end
end

function [ok, warnings] = datapath_coverage(nodes, limits, target, scenarios)
warnings = {};
fields = fieldnames(limits);
rails = cellfun(@(field) normalized_rail(nodes, field, target), fields);
ok = true(1, numel(scenarios));
for i = 1:numel(scenarios)
    for k = 1:numel(fields)
        field = fields{k};
        if rails(k) < limits.(field)(min(i, 2))
            ok(i) = false;
            warnings{end+1} = ['outside_validated_range:saturation:', scenarios{i}, ':', ...
                strrep(field, '_', '.')]; %#ok<AGROW>
        end
    end
end
end

function [ok, bounds] = search_saturation(nodes, params, target, awgnFlags, qsFlags)
fields = fieldnames(params.decision_bounds);
fields = fields(startsWith(fields, 'search_'));
ok = true;
bounds = zeros(1, 3);
if ~any(cellfun(@(field) awgnFlags.(field) || qsFlags.(field), fields)), return; end
for i = 1:numel(params.search_saturation_profiles)
    profile = params.search_saturation_profiles(i);
    fields = fieldnames(profile.rails);
    covered = true;
    for k = 1:numel(fields)
        field = fields{k};
        [~, fraction] = get_wf(nodes, strrep(field, '_', '.'));
        if fraction < profile.min_fraction || normalized_rail(nodes, field, target) < profile.rails.(field)
            covered = false;
            break;
        end
    end
    if covered
        bounds = [profile.upper_db(:).', max(profile.upper_db)];
        return;
    end
end
ok = false;
end

function [W, F, Vmax] = get_wf(nodes, name)
fn = strrep(name, '.', '_');
wf = nodes.(fn);
W = double(wf(1));
F = double(wf(2));
Vmax = (2^(W - 1) - 1) * 2^(-F);
end

function q = rounded_code(val, F)
scaled = val * 2^F;
q = floor(scaled);
q = q + ((scaled - q) >= 0.5);
end

function y = fx_quant_val(val, W, F)
q = rounded_code(val, F);
lo = -2^(W - 1);
hi = 2^(W - 1) - 1;
q = min(max(q, lo), hi);
y = q * 2^(-F);
end

function [exq, eq2] = quant_gauss_moments(sigX, W, F)
delta = 2^(-F);
invSqrt2 = 1 / sqrt(2);
invSqrt2Pi = 1 / sqrt(2 * pi);
if W <= 9
    kMin = -2^(W - 1);
    kMax = 2^(W - 1) - 1;
    ks = kMin:kMax;
    yk = ks * delta;
    invS = 1 / sigX;
    zb = (ks(1:end-1) + 0.5) * delta * invS;
    cdfs = [0.0, 0.5 * erfc(-zb * invSqrt2), 1.0];
    pdfs = [0.0, invSqrt2Pi * exp(-0.5 * zb.^2), 0.0];
    pk = max(0.0, diff(cdfs));
    exq = sum(yk .* (sigX * (pdfs(1:end-1) - pdfs(2:end))));
    eq2 = sum((yk.^2) .* pk);
else
    vMax = (2^(W - 1) - 1) * delta;
    z = vMax / sigX;
    sf = 0.5 * erfc(z * invSqrt2);
    pz = invSqrt2Pi * exp(-0.5 * z^2);
    s2 = sigX^2;
    exq = s2 * (1 - 2 * sf);
    eq2 = s2 * (1 - 2 * sf - 2 * z * pz) + 2 * (vMax^2) * sf + (1 - 2 * sf) * (delta^2 / 12);
end
end

function [alphaB, sigD2, sigX2, feasible] = bussgang_adc(W, F, pTarget)
delta = 2^(-F);
vMax = (2^(W - 1) - 1) * delta;
vMin = -2^(W - 1) * delta;
maxPow = 2 * max(vMax^2, vMin^2);
if W < 2 || pTarget <= 0 || pTarget >= 0.96 * maxPow
    alphaB = 0; sigD2 = inf; sigX2 = inf; feasible = false;
    return;
end
lo = sqrt(pTarget * 0.5) * 0.5;
hi = max(sqrt(pTarget * 0.5) * 2.0, 6.0 * max(vMax, delta));
[~, eq2Hi] = quant_gauss_moments(hi, W, F);
if 2 * eq2Hi < pTarget
    alphaB = 0; sigD2 = inf; sigX2 = inf; feasible = false;
    return;
end
for it = 1:28
    mid = 0.5 * (lo + hi);
    [~, eq2] = quant_gauss_moments(mid, W, F);
    if 2 * eq2 < pTarget
        lo = mid;
    else
        hi = mid;
    end
end
sigX = 0.5 * (lo + hi);
sigX2 = sigX^2;
[exq, eq2] = quant_gauss_moments(sigX, W, F);
alphaB = exq / sigX2;
sigD2 = max(1e-18, eq2 - alphaB^2 * sigX2);
feasible = (alphaB > 0.1);
end

function [pSat, varClip] = clip_gauss_var(mu, sig, vmax, centered)
pSat = zeros(size(mu));
varClip = zeros(size(mu));
deterministic = sig <= 0;
clips = deterministic & abs(mu) > vmax;
pSat(clips) = 1;
if ~centered, varClip(clips) = (abs(mu(clips)) - vmax(clips)).^2; end

stochastic = ~deterministic;
zUpper = (vmax(stochastic) - mu(stochastic)) ./ sig(stochastic);
zLower = (vmax(stochastic) + mu(stochastic)) ./ sig(stochastic);
pUpper = 0.5 * erfc(zUpper / sqrt(2));
pLower = 0.5 * erfc(zLower / sqrt(2));
p = min(1.0, pUpper + pLower);
pSat(stochastic) = p;
pdfUpper = exp(-0.5 * zUpper.^2) / sqrt(2 * pi);
pdfLower = exp(-0.5 * zLower.^2) / sqrt(2 * pi);
upper = max(0, (1 + zUpper.^2) .* pUpper - zUpper .* pdfUpper);
lower = max(0, (1 + zLower.^2) .* pLower - zLower .* pdfLower);
meanOverload = zeros(size(p));
if centered
    meanOverload = pdfUpper - zUpper .* pUpper - pdfLower + zLower .* pLower;
end
v = sig(stochastic).^2 .* max(0, upper + lower - meanOverload.^2);
v(p < 1e-12) = 0;
varClip(stochastic) = v;
end

function loss = positive_overload(mu, sigma, rail)
z = (rail - mu) / sigma;
loss = sigma * max(0.0, exp(-0.5 * z^2) / sqrt(2*pi) - z * 0.5 * erfc(z / sqrt(2)));
end

function lossDb = vit_soft_loss_db(muS, sigS, q, shift)
if muS <= 0 || sigS <= 0
    lossDb = 0.0; return;
end
L = 2^q - 1;
delta = 2^(-shift);
vFs = 0.5 * L * delta;
invSqrt2 = 1 / sqrt(2);
invSqrt2Pi = 1 / sqrt(2 * pi);
if q <= 6
    if muS > vFs + 2.5 * sigS
        lossDb = 2.0; return;
    end
    ks = 0:L;
    yk = (ks - 0.5 * L) * delta;
    edges = (ks(1:end-1) + 0.5 - 0.5 * L) * delta;
    zb = (edges - muS) / sigS;
    cdfs = [0.0, 0.5 * erfc(-zb * invSqrt2), 1.0];
    pdfs = [0.0, invSqrt2Pi * exp(-0.5 * zb.^2), 0.0];
    pk = max(0.0, diff(cdfs));
    eq = sum(yk .* pk);
    eq2 = sum((yk.^2) .* pk);
    ezq = sum(yk .* (pdfs(1:end-1) - pdfs(2:end)));
    alphaV = ezq / sigS;
    varQ = max(1e-18, eq2 - eq^2);
    if alphaV <= 1e-9 || eq <= 1e-12
        if muS > vFs, lossDb = 2.0; else, lossDb = 20.0; end
        return;
    end
    ratio = varQ / max((alphaV * sigS)^2, 1e-18);
    lossDb = min(20.0, max(0.0, 10 * log10(max(1.0, ratio))));
    if vFs <= muS + 4.0 * sigS && muS <= 8.0 * sigS
        % Only differing coded symbols enter a trellis path comparison.
        % Their left tail depends on the tilted moment of the reliability.
        levels = yk / sigS;
        unquantizedTilt = muS / sigS;
        tilt = unquantizedTilt;
        for iteration = 1:5
            weights = pk .* exp(-tilt * levels);
            second = sum(weights .* levels.^2);
            if second <= 1e-18, break; end
            first = sum(weights .* levels);
            tilt = max(0.0, min(2.0 * unquantizedTilt, tilt + first / second));
        end
        moment = sum(pk .* exp(-tilt * levels));
        exponent = -log(max(1e-18, moment));
        if exponent > 1e-12
            lossDb = min(20.0, max(0.0, 10 * log10(0.5 * unquantizedTilt^2 / exponent)));
        end
    end
else
    if muS > vFs + 2.5 * sigS
        lossDb = 2.0; return;
    end
    zHi = (vFs - muS) / sigS;
    zLo = (-vFs - muS) / sigS;
    pHi = 0.5 * erfc(zHi * invSqrt2);
    pLo = 0.5 * erfc(-zLo * invSqrt2);
    pIn = max(0.0, 1 - pHi - pLo);
    phiHi = invSqrt2Pi * exp(-0.5 * zHi^2);
    phiLo = invSqrt2Pi * exp(-0.5 * zLo^2);
    eq = muS * pIn + sigS * (phiLo - phiHi) + vFs * (pHi - pLo);
    e2In = (muS^2 + sigS^2) * pIn + 2 * muS * sigS * (phiLo - phiHi) + (sigS^2) * (zLo * phiLo - zHi * phiHi);
    eq2 = e2In + (vFs^2) * (pHi + pLo) + pIn * (delta^2 / 12);
    alphaV = pIn;
    varQ = max(1e-18, eq2 - eq^2);
    if alphaV <= 1e-9 || eq <= 1e-12
        if muS > vFs, lossDb = 2.0; else, lossDb = 20.0; end
        return;
    end
    ratio = varQ / max((alphaV * sigS)^2, 1e-18);
    lossDb = min(20.0, max(0.0, 10 * log10(max(1.0, ratio))));
end
end

function lossDb = deadzone_pilot_loss_db(hMag, sigY, F, P)
delta = 2^(-F);
if delta <= 1.2 * (hMag + sigY)
    lossDb = 0.0; return;
end
invS = 1 / max(sigY, 1e-9);
invSqrt2 = 1 / sqrt(2);
ks = -4:4;
yk = ks * delta;
za = ((ks - 0.5) * delta - hMag) * invS;
zb = ((ks + 0.5) * delta - hMag) * invS;
pk = max(0.0, 0.5 * erfc(-zb * invSqrt2) - 0.5 * erfc(-za * invSqrt2));
eq = sum(yk .* pk);
beta = eq / max(hMag, 1e-12);
if beta <= 0.15
    lossDb = 11.5;
elseif P == 2 && beta < 0.85
    lossDb = max(0.0, -10 * log10(max(0.2, beta)));
else
    lossDb = 0.0;
end
end

function [mmDb, dIsi] = mf_coef_loss(W, F, params)
h = params.taps;
hq = zeros(size(h));
for k = 1:numel(h)
    hq(k) = fx_quant_val(h(k), W, F);
end
num = sum(h .* hq);
denQ = sum(hq.^2);
if denQ <= 1e-12 || abs(num) <= 1e-12
    mmDb = 30.0; dIsi = 10.0; return;
end
rho = (num^2) / denQ;
mmDb = max(0.0, -10 * log10(min(1.0, rho)));
pq = conv(h, hq);
peak = pq(48);
if abs(peak) <= 1e-12
    mmDb = 30.0; dIsi = 10.0; return;
end
isiQ = sum((pq(params.isiIdx) / peak).^2);
dIsi = max(0.0, isiQ - params.isi0);
end

function ber = interp_awgn_ber(gDb, params)
xs = params.awgn_ber_curve.ebno_db(:).';
lys = params.logBer;
hiSlope = params.awgn_ber_curve.hi_slope;
if gDb <= xs(1)
    ber = 0.5; return;
end
if gDb >= xs(end)
    ber = min(0.5, exp(lys(end) - hiSlope * (gDb - xs(end))));
    return;
end
idx = find(xs <= gDb, 1, 'last');
if idx >= numel(xs), idx = numel(xs) - 1; end
t = (gDb - xs(idx)) / (xs(idx + 1) - xs(idx));
ber = min(0.5, exp(lys(idx) * (1 - t) + lys(idx + 1) * t));
end

function lossDb = interp_vit_depth(depth, isQs, params)
ds = params.vit_depth_loss_db.depth(:).';
if isQs
    ys = params.vit_depth_loss_db.qs_db(:).';
else
    ys = params.vit_depth_loss_db.awgn_db(:).';
end
if depth >= ds(end)
    lossDb = 0.0; return;
end
if depth <= ds(1)
    lossDb = ys(1) * (ds(1) / max(1.0, depth)); return;
end
idx = find(ds <= depth, 1, 'last');
t = (depth - ds(idx)) / (ds(idx + 1) - ds(idx));
lossDb = ys(idx) * (1 - t) + ys(idx + 1) * t;
end

function pt = eval_channel_point(formats, vit, params, G, P, ebnoDb, adcState, mfState, scaleRatio, linearFields, clipFields)
cal = params.calibration;
phy = params.phy;

Ap = 10^(phy.pilot_amp_db / 20);
As = 10^(phy.sync_amp_db / 20);
At = phy.traffic_amp;
R = 1.0;
Stx = 1 / sqrt(Ap^2 + As^2 + At^2);
ebChip = phy.chips_per_frame / phy.payload_bits_9600;
invSqrt2 = 1 / sqrt(2);
cRk = invSqrt2 / At;
cPil = invSqrt2 / Ap;
alphaMa = phy.pilot_ma_len / phy.pilot_ma_div;

sigW2 = (At * Stx)^2 * ebChip / 10^(ebnoDb / 10);
if ~adcState.ok
    pnv = zeros(1, numel(linearFields));
    pt = struct('lossDb', 30.0, 'linDb', 30.0, 'nonlinDb', 0.0, 'satDb', 0.0, ...
        'mfCoefDb', 0.0, 'vitSoftDb', 0.0, 'perNodeVar', pnv, 'sigN2', 1.0, ...
        'satProb', [], 'feasible', false);
    return;
end

alphaB = adcState.alphaB;
sigD2Adc = adcState.sigD2;
sigX2Adc = adcState.sigX2;

gAgc2 = (2 * sigX2Adc) / (0.25 * G + sigW2);
H2 = (alphaB^2) * gAgc2 * (Stx^2) * G;
sigZth2 = (alphaB^2) * gAgc2 * sigW2 / (128 * At^2);
sigHth2 = (127 / 16384) * (alphaB^2) * gAgc2 * sigW2 / (128 * Ap^2);
sigNsoft2 = R * (alphaMa^2) * H2 * sigZth2;

F_adc = formats.adc_out(1);
F_mfin = formats.mf_input(1);
V_mfin = formats.mf_input(2);
F_mfcoef = formats.mf_coef(1);
F_mfprod = formats.mf_product(1);
V_mfprod = formats.mf_product(2);
F_mfacc = formats.mf_acc(1);
V_mfacc = formats.mf_acc(2);
F_mfout = formats.mf_out(1);
V_mfout = formats.mf_out(2);
F_fngin = formats.finger_input(1);
V_fngin = formats.finger_input(2);
F_des = formats.finger_despread(1);
V_des = formats.finger_despread(2);
F_racc = formats.rake_acc(1);
V_racc = formats.rake_acc(2);
F_rsh = formats.rake_shift(1);
V_rsh = formats.rake_shift(2);
F_rcoef = formats.rake_scaleCoef(1);
F_rsym = formats.rake_sym(1);
V_rsym = formats.rake_sym(2);
F_pacc = formats.pilot_acc(1);
V_pacc = formats.pilot_acc(2);
F_psh = formats.pilot_shift(1);
V_psh = formats.pilot_shift(2);
F_pcoef = formats.pilot_scaleCoef(1);
F_psym = formats.pilot_sym(1);
V_psym = formats.pilot_sym(2);
F_pma = formats.pilot_maAcc(1);
V_pma = formats.pilot_maAcc(2);
F_hhat = formats.pilot_hHat(1);
V_hhat = formats.pilot_hHat(2);
F_wgt = formats.rake_weighted(1);
V_wgt = formats.rake_weighted(2);
F_mrc = formats.rake_mrc(1);
V_mrc = formats.rake_mrc(2);
F_soft = formats.rake_soft(1);
V_soft = formats.rake_soft(2);

qvar = @(F) (2^(-2 * F)) / 12;

K_front = R * (alphaMa^2) * H2 * (cRk^2 / 32) + R * (127 / 16384) * (cPil^2 / 32) * (H2 + 2 * P * sigZth2);
K_des   = R * (alphaMa^2) * H2 * (cRk^2 / 64) + R * (127 / 16384) * (cPil^2 / 64) * (H2 + 2 * P * sigZth2);
K_racc  = R * (alphaMa^2) * H2 * (cRk^2 / 64);
K_rsh   = R * (alphaMa^2) * H2 * (cRk^2);
K_rsym  = R * (alphaMa^2) * H2;
K_pacc  = R * (127 / 16384) * (cPil^2 / 64) * (H2 + 2 * P * sigZth2);
K_psh   = R * (127 / 16384) * (cPil^2) * (H2 + 2 * P * sigZth2);
K_psym  = R * (127 / 16384) * (H2 + 2 * P * sigZth2);
K_hhatW = R * (H2 + 2 * P * sigZth2);

pnv = struct();
pnv.adc_out = K_front * sigD2Adc;
v_mfin = 0; if F_mfin < F_adc, v_mfin = max(0, qvar(F_mfin) - qvar(F_adc)); end
pnv.mf_input = K_front * v_mfin;
F_mfin_eff = min(F_adc, F_mfin);
sigMfIq2 = (alphaB^2) * sigX2Adc;
taps2 = params.taps2;
v_mfprod = 0; if F_mfprod < F_mfin_eff + F_mfcoef, v_mfprod = sum(min(qvar(F_mfprod), taps2 * sigMfIq2)); end
pnv.mf_product = K_front * v_mfprod;
F_mfprod_eff = min(F_mfprod, F_mfin_eff + F_mfcoef);
v_mfacc = 0; if F_mfacc < F_mfprod_eff, v_mfacc = sum(min(qvar(F_mfacc), taps2 * sigMfIq2)); end
pnv.mf_acc = K_front * v_mfacc;
F_mfacc_eff = min(F_mfacc, F_mfprod_eff);
v_mfout = 0; if F_mfout < F_mfacc_eff, v_mfout = qvar(F_mfout); end
pnv.mf_out = K_front * v_mfout;
F_mfout_eff = min(F_mfout, F_mfacc_eff);
v_fngin = 0; if F_fngin < F_mfout_eff, v_fngin = max(0, qvar(F_fngin) - qvar(F_mfout_eff)); end
pnv.finger_input = K_front * v_fngin;
F_fngin_eff = min(F_mfout_eff, F_fngin);
v_des = 0; if F_des < F_fngin_eff, v_des = qvar(F_des); end
pnv.finger_despread = K_des * v_des;
F_des_eff = min(F_des, F_fngin_eff);

v_racc = 0; if F_racc < F_des_eff, v_racc = qvar(F_racc); end
pnv.rake_acc = K_racc * v_racc;
F_racc_eff = min(F_racc, F_des_eff);
v_rsh = 0; if F_rsh < F_racc_eff + 6, v_rsh = qvar(F_rsh); end
pnv.rake_shift = K_rsh * v_rsh;
F_rsh_eff = min(F_rsh, F_racc_eff + 6);
v_rsym = 0; if F_rsym < F_rsh_eff + F_rcoef, v_rsym = qvar(F_rsym); end
pnv.rake_sym = K_rsym * v_rsym;
F_rsym_eff = min(F_rsym, F_rsh_eff + F_rcoef);

v_pacc = 0; if F_pacc < F_des_eff, v_pacc = qvar(F_pacc); end
pnv.pilot_acc = K_pacc * v_pacc;
F_pacc_eff = min(F_pacc, F_des_eff);
v_psh = 0; if F_psh < F_pacc_eff + 6, v_psh = qvar(F_psh); end
pnv.pilot_shift = K_psh * v_psh;
F_psh_eff = min(F_psh, F_pacc_eff + 6);
v_psym = 0; if F_psym < F_psh_eff + F_pcoef, v_psym = qvar(F_psym); end
pnv.pilot_sym = K_psym * v_psym;
F_psym_eff = min(F_psym, F_psh_eff + F_pcoef);
v_pma = 0; if F_pma < F_psym_eff, v_pma = (384 / 16384) * qvar(F_pma); end
pnv.pilot_maAcc = K_hhatW * v_pma;
F_pma_eff = min(F_pma, F_psym_eff);

v_hhat = 0; if F_hhat < F_pma_eff + 7, v_hhat = qvar(F_hhat); end
if v_hhat > 0
    wBusy = sigHth2 / (sigHth2 + v_hhat);
    staticWeight = cal.hhat_static_weight;
    if P == 2 && isfield(cal, 'hhat_static_weight_qs')
        staticWeight = cal.hhat_static_weight_qs;
    end
    K_hhatStatic = staticWeight * (2 * P - 1) * (sigNsoft2 / max(H2, 1e-12));
    pnv.pilot_hHat = (wBusy * K_hhatW + (1 - wBusy) * K_hhatStatic) * v_hhat;
else
    pnv.pilot_hHat = 0.0;
end
F_hhat_eff = min(F_hhat, F_pma_eff + 7);

v_wgt = 0; if F_wgt < F_hhat_eff + F_rsym_eff, v_wgt = P * qvar(F_wgt); end
pnv.rake_weighted = R * v_wgt;
F_wgt_eff = min(F_wgt, F_hhat_eff + F_rsym_eff);
v_mrc = 0; if F_mrc < F_wgt_eff, v_mrc = P * qvar(F_mrc); end
pnv.rake_mrc = R * v_mrc;
F_mrc_eff = min(F_mrc, F_wgt_eff);
v_soft = 0; if F_soft < F_mrc_eff, v_soft = max(0, qvar(F_soft) - qvar(F_mrc_eff)); end
pnv.rake_soft = R * v_soft;
F_soft_eff = min(F_soft, F_mrc_eff);

% Clipping distortion
sigAdcIq = sqrt(sigX2Adc);
sigMfIq = alphaB * sigAdcIq;
sigDesIq = sqrt(2) * sigMfIq;
sigRaccIq = 8 * sigDesIq;
sigPaccIq = sqrt((64 * alphaB * sqrt(gAgc2) * Stx * Ap * sqrt(G / P) * sqrt(2))^2 / 2 + 64 * sigDesIq^2);
muH = alphaMa * sqrt(H2 / (2 * P));
sigH = sqrt(sigHth2);
muZ = sqrt(H2 / (2 * P));
sigZ = sqrt(sigZth2);
muWgt = alphaMa * H2 / P;
sigWgt = sqrt(sigNsoft2 / P);
muSoft = alphaMa * H2;
sigSoft = sqrt(sigNsoft2);

clipSpecs = [ ...
    0.0,        sigMfIq,          V_mfin,   K_front; ...
    0.0,        0.42 * sigMfIq,   V_mfprod, 4 * K_front; ...
    0.0,        1.15 * sigMfIq,   V_mfacc,  2 * K_front; ...
    0.0,        sigMfIq,          V_mfout,  K_front; ...
    0.0,        sigMfIq,          V_fngin,  K_front; ...
    0.0,        sigDesIq,         V_des,    K_des; ...
    0.0,        sigRaccIq,        V_racc,   K_rsh / 4096; ...
    0.0,        sigRaccIq / 64,   V_rsh,    K_rsh; ...
    muZ,        sigZ,             V_rsym,   K_rsym; ...
    0.0,        sigPaccIq,        V_pacc,   K_psh / 4096; ...
    0.0,        sigPaccIq / 64,   V_psh,    K_psh; ...
    muH,        sqrt(128) * sigH, V_psym,   K_psym; ...
    127 * muH,  127 * sigH,       V_pma,    K_hhatW / 16384; ...
    muH,        sigH,             V_hhat,   K_hhatW; ...
    muWgt,      sigWgt,           V_wgt,    P; ...
    muSoft,     sigSoft,          V_mrc,    1.0; ...
    muSoft,     sigSoft,          V_soft,   1.0; ...
];
[clipProbability, clipVariance] = clip_gauss_var(clipSpecs(:, 1), clipSpecs(:, 2), clipSpecs(:, 3), P > 1);
satProb = clipProbability.';
satTerms = cal.sat_clip_gain * clipSpecs(:, 4) .* clipVariance;
satVarTot = sum(satTerms);
for k = 1:numel(clipFields)
    if satTerms(k) > 0
        name = clipFields{k};
        pnv.(name) = pnv.(name) + satTerms(k);
    end
end

% Asymmetric round-half-to-+inf (floor(x+0.5)) DC bias on Walsh-0 pilot & rake.acc
bChipDes = 0.0; if F_des < F_fngin_eff, bChipDes = 0.5 * 2^(-F_fngin_eff); end
bChipPacc = 0.0; if F_pacc < F_des_eff, bChipPacc = 0.5 * 2^(-F_des_eff); end
bH0 = alphaMa * cPil * (bChipDes + bChipPacc);
if P == 1
    pilotMean = sqrt(2) * Ap * sqrt(H2);
    lossAcc = cPil * positive_overload(64 * pilotMean, sigRaccIq, V_pacc) / 64;
    lossShift = cPil * positive_overload(pilotMean - lossAcc / cPil, sigRaccIq / 64, V_psh);
    maMean = 128 * (alphaMa * (sqrt(H2) - lossAcc - lossShift) + bH0);
    maSigma = 128 * sigH;
    history = field_or(cal, 'awgn_pilot_ma_history_sigma', 2.5);
    lossMa = max(0.0, maMean + history * maSigma - V_pma) / 128;
    maIndex = strcmp('pilot_maAcc', clipFields);
    satProb(maIndex) = max(satProb(maIndex), 0.5 * erfc((V_pma - maMean) / (sqrt(2) * maSigma)));
    values = cal.sat_clip_gain * K_hhatW * [alphaMa * lossAcc, alphaMa * lossShift, lossMa].^2;
    measuredPeak = params.node_ref_peaks.pilot_maAcc.awgn * sqrt(adcState.targetPower);
    if V_pma < measuredPeak
        boundDb = field_or(cal, 'awgn_pilot_ma_clip_floor_db', 0.0);
        values(3) = max(values(3), sigNsoft2 * expm1(log(10) * boundDb / 10));
    end
    satVarTot = satVarTot + sum(values);
    pnv.pilot_acc = pnv.pilot_acc + values(1);
    pnv.pilot_shift = pnv.pilot_shift + values(2);
    pnv.pilot_maAcc = pnv.pilot_maAcc + values(3);
end
if bH0 > 0
    varHBias = R * (2 * P * bH0^2) * sigZth2 * (1 + 0.5 / P);
    if bChipDes > 0
        pnv.finger_despread = pnv.finger_despread + varHBias * (bChipDes / (bChipDes + bChipPacc));
    end
    if bChipPacc > 0
        pnv.pilot_acc = pnv.pilot_acc + varHBias * (bChipPacc / (bChipDes + bChipPacc));
    end
end

bRacc = 0.0; if F_racc < F_des_eff, bRacc = 0.5 * 2^(-F_des_eff); end
if bRacc > 0
    bZ0 = cRk * bRacc;
    hEffNorm = sqrt(H2 + 2 * P * bH0^2);
    bSoft = alphaMa * hEffNorm * sqrt(2) * bZ0;
    pnv.rake_acc = pnv.rake_acc + bSoft^2;
end

psymDzDb = 0.0;
if F_psym < F_psh_eff + F_pcoef
    psymDzDb = deadzone_pilot_loss_db(sqrt(H2 / P), sqrt(128) * sigH, F_psym, P);
end
if psymDzDb > 0
    pnv.pilot_sym = pnv.pilot_sym + sigNsoft2 * (10^(psymDzDb / 10) - 1);
end

linearVariance = cell2mat(struct2cell(pnv)).';
linVarTot = sum(linearVariance);
linOnly = max(0.0, linVarTot - satVarTot);
linLossDb = 10 * log10(1 + linOnly / sigNsoft2);
satLossDb = 10 * log10(1 + satVarTot / (sigNsoft2 + linOnly));

isiDb = 10 * log10(1 + (G * mfState.dIsi) / sigW2);
mfTotDb = mfState.mmDb + isiDb;

hScaleInfl = sqrt(1 + (2 * P * bH0^2) / max(H2, 1e-12));
muDecoder = muSoft * scaleRatio * hScaleInfl;
sigDecoder = sqrt(sigNsoft2 + linVarTot) * scaleRatio * hScaleInfl;
shift = double(vit.shift);
vitSoftDb = cal.vit_soft_gain * vit_soft_loss_db( ...
    muDecoder, sigDecoder, double(vit.q), shift);
if sigDecoder > 0
    % The dyadic levels share residues. Viterbi quantizes L/2 - soft * 2^shift,
    % which reverses its tie bias in signed soft units.
    deltaVit = 2^(-shift);
    sharedStep = 2^(-max(shift, F_soft_eff));
    dcMrc = 0;
    dcSoft = 0;
    dcShift = 0;
    if F_mrc < F_wgt_eff, dcMrc = P * 0.5 * 2^(-F_wgt_eff); end
    if F_soft < F_mrc_eff, dcSoft = 0.5 * 2^(-F_mrc_eff); end
    if P == 1 && F_rsh < F_racc_eff + 6
        dcShift = (alphaMa * sqrt(H2) + 2 * bH0) * cRk * 0.5 * 2^(-F_racc_eff - 6);
    end
    netBias = dcMrc + dcSoft + dcShift - 0.5 * sharedStep;
    rail = 0.5 * (2^double(vit.q) - 1) * deltaVit;
    centralMass = 0.5 * (erfc((muDecoder - rail) / (sigDecoder * sqrt(2))) ...
        - erfc((muDecoder + rail) / (sigDecoder * sqrt(2))));
    correction = max(0, centralMass) * (netBias^2 - sharedStep^2 / 12);
    vitSoftDb = max(0, vitSoftDb + 10 * log1p(correction / (sigDecoder^2 + deltaVit^2 / 12)) / log(10));
end

pt = struct( ...
    'lossDb', linLossDb + satLossDb + mfTotDb + vitSoftDb, ...
    'linDb', linLossDb, ...
    'nonlinDb', mfTotDb + vitSoftDb, ...
    'satDb', satLossDb, ...
    'mfCoefDb', mfTotDb, ...
    'vitSoftDb', vitSoftDb, ...
    'perNodeVar', linearVariance, ...
    'sigN2', sigNsoft2, ...
    'satProb', satProb, ...
    'feasible', true);
end

function [margins, flags] = calc_margins(nodes, params, allNodes, scenKey, pTarget, constantPeaks, constantFlags)
margins = struct();
flags = struct();
if strcmp(scenKey, 'awgn_9600')
    refKey = 'awgn';
else
    refKey = 'qs';
end
sqNodes = {'agc.sq', 'agc.acc', 'agc.threshLo', 'agc.threshHi', ...
    'search.sq', 'search.instEnergy', 'search.iirDiff', ...
    'search.iirStep', 'search.avgEnergy', 'search.floorSum', ...
    'rake.weighted', 'rake.mrc', 'rake.repAcc', 'rake.soft'};
for k = 1:numel(allNodes)
    nd = allNodes{k};
    fn = strrep(nd, '.', '_');
    [~, ~, vmax] = get_wf(nodes, nd);
    pk = params.node_ref_peaks.(fn).(refKey);
    if isfield(constantPeaks, fn)
        pk = constantPeaks.(fn);
    else
        if ismember(nd, sqNodes)
            pk = pk * pTarget;
        else
            pk = pk * sqrt(pTarget);
        end
    end
    mBits = log2(max(vmax, 1e-12) / max(pk, 1e-12));
    margins.(fn) = round(mBits, 3);
    if isfield(constantFlags, fn) && ~strcmp(nd, 'agc.acc')
        flags.(fn) = constantFlags.(fn);
    else
        flags.(fn) = mBits < 0.0 || field_or(constantFlags, fn, false);
    end
end
end
