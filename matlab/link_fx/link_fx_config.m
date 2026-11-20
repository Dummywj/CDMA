function cfg = link_fx_config(overrides)
% Initialize configuration for the streaming fixed-point CDMA link (stage 9).
% Wraps link_config and adds per-stage fixed switches, fx formats, hardware-friendly
% algorithmic switches, fixed Viterbi config, and sync-channel hooks (Req 5).
fxLinkDir = fileparts(mfilename('fullpath'));
addpath(fxLinkDir);
addpath(fullfile(fxLinkDir, '..', 'link'));
addpath(fullfile(fxLinkDir, '..', 'syncrake'));
addpath(fullfile(fxLinkDir, '..', 'fixed'));

if nargin < 1 || isempty(overrides), overrides = struct(); end
assert(isstruct(overrides) && isscalar(overrides), 'overrides must be a scalar struct.');

% Separate link_fx-specific fields from base link_config overrides.
fxOnlyFields = {'hwFriendly', 'fixed', 'allFixed', 'fx', 'vit', ...
    'timingInit', 'searchWindowStart', 'searchWindowLength', ...
    'fingerWalshCodes', 'fingerWalshNames', 'fingerWalshScales', ...
    'searchIirShifts', 'searchLockNum', 'searchLockDen', ...
    'searchUnlockNum', 'searchUnlockDen', 'searchReassignNum', 'searchReassignDen', ...
    'searchRefineNum', 'searchRefineDen', 'recordProbes', 'recordRanges', 'recordSoftAll'};

baseOv = overrides;
for k = 1:numel(fxOnlyFields)
    if isfield(baseOv, fxOnlyFields{k})
        baseOv = rmfield(baseOv, fxOnlyFields{k});
    end
end

% Sync searchWindowStart/Length into base searchMinDelay/searchMaxDelay if provided.
if isfield(overrides, 'searchWindowStart') && ~isfield(baseOv, 'searchMinDelay')
    baseOv.searchMinDelay = overrides.searchWindowStart;
end
if isfield(overrides, 'searchWindowLength') && ~isfield(baseOv, 'searchMaxDelay')
    winStart = 0;
    if isfield(baseOv, 'searchMinDelay'), winStart = baseOv.searchMinDelay; end
    baseOv.searchMaxDelay = winStart + overrides.searchWindowLength;
end

cfg = link_config(baseOv);

% Hardware-friendly algorithmic mode (Req 3): default true.
% Set false with all fixed=false to reproduce a9c75c0 float bit-exact.
cfg.hwFriendly = true;
if isfield(overrides, 'hwFriendly')
    cfg.hwFriendly = logical(overrides.hwFriendly);
end

% Independent per-stage float/fixed switches (Req 1).
stages = {'Tx', 'TxFIR', 'ADC', 'AGC', 'MF', 'Searcher', 'Pilot', 'Rake', 'Viterbi'};
allFx = isfield(overrides, 'allFixed') && logical(overrides.allFixed);
cfg.fixed = struct();
for k = 1:numel(stages)
    cfg.fixed.(stages{k}) = allFx;
end
if isfield(overrides, 'fixed')
    fNames = fieldnames(overrides.fixed);
    for k = 1:numel(fNames)
        assert(ismember(fNames{k}, stages), 'Unknown fixed stage: %s', fNames{k});
        cfg.fixed.(fNames{k}) = logical(overrides.fixed.(fNames{k}));
    end
end

% Fixed-point formats (F1 wide s(38,22)-class defaults).
% Full-precision MAC s(53,45) for FIR product/acc enables exactFIR fast path (bit-exact with strict).
fFirMac = fx_fmt(53, 45);
defaultNodes = struct( ...
    'txfir_product', fFirMac, 'txfir_acc', fFirMac, ...
    'mf_product',    fFirMac, 'mf_acc',    fFirMac);
cfg.fx = struct( ...
    'signal',      fx_fmt(38, 22), ...
    'coef',        fx_fmt(25, 23), ...
    'acc',         fx_fmt(50, 22), ...
    'energy',      fx_fmt(50, 22), ...
    'soft',        fx_fmt(38, 22), ...
    'agcDetector', fx_fmt(38, 18), ...
    'exactFIR',    true, ...
    'nodes',       defaultNodes);
if isfield(overrides, 'fx')
    xNames = fieldnames(overrides.fx);
    for k = 1:numel(xNames)
        cfg.fx.(xNames{k}) = overrides.fx.(xNames{k});
    end
end

% Fixed Viterbi configuration (Req 4).
% Default depth=[] means full-frame nTotal (192/96/48).
% F1 wide: q=13, shift=12 (FS +/-1.0, step 2^-12=2.44e-4 << AWGN soft RMS ~0.025).
cfg.vit = struct( ...
    'q',             13, ...
    'scale',         1, ...
    'shift',         12, ...
    'branchWidth',   14, ...
    'metricWidth',   20, ...
    'normalization', 'minimum', ...
    'depth',         []);
if isfield(overrides, 'vit')
    vNames = fieldnames(overrides.vit);
    for k = 1:numel(vNames)
        cfg.vit.(vNames{k}) = overrides.vit.(vNames{k});
    end
end

% Hardware-friendly Searcher parameters (Req 3: shift IIR + dyadic thresholds).
cfg.searchIirShifts   = [0, 1, 2, 2, 3]; % alpha = 1, 1/2, 1/4, 1/4, 1/8
cfg.searchLockNum     = 13; cfg.searchLockDen     = 8;  % 1.625 (vs 1.6)
cfg.searchUnlockNum   = 11; cfg.searchUnlockDen   = 8;  % 1.375 (vs 1.35)
cfg.searchReassignNum = 5;  cfg.searchReassignDen = 4;  % 1.25  (exact)
cfg.searchRefineNum   = 17; cfg.searchRefineDen   = 16; % 1.0625 (vs 1.05)

% Precomputed unit-sign PN sequences (+/-1) and unit sync waveform (+/-1).
cfg.shortPnI = sign(real(cfg.shortPn));
cfg.shortPnQ = sign(imag(cfg.shortPn));
if cfg.syncAmplitude > 0
    cfg.syncWaveUnit = cfg.syncWave / cfg.syncAmplitude;
else
    cfg.syncWaveUnit = zeros(size(cfg.syncWave));
end

% --- Hooks for later power-on / sync-channel flow (Req 5) ---
% 5a. Explicit time reference state (system time / PN phase / frame offset).
cfg.timingInit = struct('sysChipCount', int64(0), 'pnPhase', int64(0), 'frameOffsetChips', int64(0));
if isfield(overrides, 'timingInit')
    cfg.timingInit = overrides.timingInit;
end

% 5b. Parameterised Searcher window (start, length in chips and samples).
cfg.searchWindowStart = cfg.searchMinDelay;
cfg.searchWindowLength = cfg.searchMaxDelay - cfg.searchMinDelay;
cfg.searchWindowStartSamples = cfg.searchMinDelaySamples;
cfg.searchWindowLengthSamples = cfg.searchMaxDelaySamples - cfg.searchMinDelaySamples + 1;

% 5c. Configurable Walsh despreading list per finger (default: [W0 pilot, W1 traffic]).
cfg.fingerWalshCodes = [ones(64, 1), cfg.trafficWalsh(:)];
cfg.fingerWalshNames = {'pilot', 'traffic'};
cfg.fingerWalshScales = [cfg.pilotAmplitude, cfg.trafficAmplitudeEff];
if isfield(overrides, 'fingerWalshCodes'), cfg.fingerWalshCodes = overrides.fingerWalshCodes; end
if isfield(overrides, 'fingerWalshNames'), cfg.fingerWalshNames = overrides.fingerWalshNames; end
if isfield(overrides, 'fingerWalshScales'), cfg.fingerWalshScales = overrides.fingerWalshScales; end

% Optional instrumentation flags.
cfg.recordProbes = false;
cfg.recordRanges = false;
cfg.recordSoftAll = false;
if isfield(overrides, 'recordProbes'), cfg.recordProbes = logical(overrides.recordProbes); end
if isfield(overrides, 'recordRanges'), cfg.recordRanges = logical(overrides.recordRanges); end
if isfield(overrides, 'recordSoftAll'), cfg.recordSoftAll = logical(overrides.recordSoftAll); end
end
