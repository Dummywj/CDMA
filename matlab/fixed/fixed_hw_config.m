function cfg = fixed_hw_config(cfg, varargin)
%FIXED_HW_CONFIG Hardware-oriented streaming format and control defaults.
% Integer bits include the sign bit for signed groups.  A format is
% represented by s(I+F,F), so the RTL width is W=I+F.
if nargin < 1 || isempty(cfg)
    cfg = struct();
end
if ~isfield(cfg,'hw') || ~isstruct(cfg.hw)
    cfg.hw = struct();
end

% Baseline chosen with two integer guard bits where the R1 range probes have
% large tails.  R5 may change every I/F entry independently.
groups = struct();
groups.txSum       = fmt(3,10);
groups.txFirOut    = fmt(3,10);
groups.adcCode     = fmt(3,2);       % fixed 5-bit signed ADC, W=5
groups.mfOut       = fmt(9,10);
groups.searchAcc   = fmt(14,10);
groups.searchEnergy= fmt(29,8);
groups.pilotH      = fmt(3,10);
groups.rakeCombine = fmt(9,8);
groups.soft        = fmt(8,8);
groups.vitReliability = fmt(8,0,'signed',false);
groups.vitPathMetric  = fmt(14,0,'signed',false,'overflow','sat');
names = fieldnames(groups);
for k = 1:numel(names)
    if ~isfield(cfg.hw,'groups') || ~isfield(cfg.hw.groups,names{k})
        cfg.hw.groups.(names{k}) = groups.(names{k});
    end
    if ~isfield(cfg.hw.groups.(names{k}),'I')
        cfg.hw.groups.(names{k}).I = cfg.hw.groups.(names{k}).W;
    end
end

if ~isfield(cfg.hw,'coefficientF'), cfg.hw.coefficientF = 10; end
if ~isfield(cfg.hw,'coefficientW'), cfg.hw.coefficientW = 11; end
% Complex RMS target 16 codes^2 gives approximately 4-sigma component
% headroom in the signed [-4,3.75] physical ADC range.
if ~isfield(cfg.hw,'agcTargetCodePower'), cfg.hw.agcTargetCodePower = 16; end
if ~isfield(cfg.hw,'agcStepDb'), cfg.hw.agcStepDb = 0.5; end
if ~isfield(cfg.hw,'agcMinCommand'), cfg.hw.agcMinCommand = -48; end
if ~isfield(cfg.hw,'agcMaxCommand'), cfg.hw.agcMaxCommand = 48; end
if ~isfield(cfg.hw,'agcBlockSamples'), cfg.hw.agcBlockSamples = 1024; end
if ~isfield(cfg.hw,'strict'), cfg.hw.strict = false; end
if ~isfield(cfg.hw,'fullPrecisionFIR'), cfg.hw.fullPrecisionFIR = true; end
if ~isfield(cfg.hw,'pilotWindow'), cfg.hw.pilotWindow = 65536; end
if ~isfield(cfg.hw,'adcBits'), cfg.hw.adcBits = 5; end
cfg.fixedHw = true;
assert(cfg.hw.coefficientW == 11 && cfg.hw.coefficientF >= 1 && ...
    cfg.hw.coefficientF < cfg.hw.coefficientW);
assert(cfg.hw.adcBits == 5 && cfg.hw.groups.adcCode.W == 5);
cfg.hw.txFirCoefficients = fx_node(cfg.txScale/sqrt(2)*cfg.matchFilterTaps(:), ...
    fx_fmt(cfg.hw.coefficientW,cfg.hw.coefficientF), 'tx.fir.coef');
cfg.hw.mfCoefficients = fx_node(cfg.matchFilterTaps(:), ...
    fx_fmt(cfg.hw.coefficientW,cfg.hw.coefficientF), 'mf.coef');
cfg.hw.internalWidths = internal_widths(cfg);
end

function f = fmt(I,F,varargin)
f = fx_fmt(I+F,F,varargin{:});
f.I = I;
f.F = F;
f.W = I+F;
end

function w = internal_widths(cfg)
g = cfg.hw.groups;
Nfir = numel(cfg.matchFilterTaps);
w = struct();
w.txFirProduct = struct('I',g.txSum.I+cfg.hw.coefficientW-cfg.hw.coefficientF, ...
    'F',g.txSum.F+cfg.hw.coefficientF, 'W',g.txSum.W+cfg.hw.coefficientW);
w.txFirAccumulator = struct('I',w.txFirProduct.I+ceil(log2(max(1,Nfir))), ...
    'F',w.txFirProduct.F, 'W',w.txFirProduct.W+ceil(log2(max(1,Nfir))));
w.mfProduct = struct('I',g.adcCode.I+cfg.hw.coefficientW-cfg.hw.coefficientF, ...
    'F',g.adcCode.F+cfg.hw.coefficientF, 'W',g.adcCode.W+cfg.hw.coefficientW);
w.mfAccumulator = struct('I',w.mfProduct.I+ceil(log2(max(1,Nfir))), ...
    'F',w.mfProduct.F, 'W',w.mfProduct.W+ceil(log2(max(1,Nfir))));
w.searchCoherent = struct('I',g.mfOut.I+cfg.hw.groups.searchAcc.I, ...
    'F',g.mfOut.F+10, 'W',g.mfOut.W+ceil(log2(cfg.searcherM)));
w.pilotAccumulator = struct('I',g.mfOut.I+ceil(log2(cfg.hw.pilotWindow)), ...
    'F',g.mfOut.F+10, 'W',g.mfOut.W+ceil(log2(cfg.hw.pilotWindow)));
w.rakeAccumulator = struct('I',g.mfOut.I+6, 'F',g.mfOut.F, ...
    'W',g.mfOut.W+6);
end
