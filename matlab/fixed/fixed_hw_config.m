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

% Selected baseline after the R2 stage-6-style sweep. R5 may change every
% integer and fractional entry independently.
groups = struct();
groups.txSum       = fmt(2,2);       % exact set {-1.75:0.25:1.75}
groups.txFirOut    = fmt(2,8);
groups.adcCode     = fmt(3,2);       % fixed 5-bit signed ADC, W=5
groups.mfOut       = fmt(8,8);
groups.searchAcc   = fmt(11,8);
groups.searchEnergy= fmt(8,16);
groups.pilotH      = fmt(3,8);
groups.rakeCombine = fmt(7,8);
groups.soft        = fmt(7,8);
groups.vitReliability = fmt(8,0,'signed',false);
groups.vitPathMetric  = fmt(14,0,'signed',false,'overflow','sat');
names = fieldnames(groups);
for k = 1:numel(names)
    name = names{k};
    group = groups.(name);
    if isfield(cfg.hw,'groups') && isfield(cfg.hw.groups,name)
        overrides = cfg.hw.groups.(name);
        fields = fieldnames(overrides);
        for j = 1:numel(fields)
            group.(fields{j}) = overrides.(fields{j});
        end
        if isfield(overrides,'W') && ~isfield(overrides,'I')
            group.I = group.W - group.F;
        end
    end
    group.W = group.I + group.F;
    cfg.hw.groups.(name) = group;
end

if ~isfield(cfg.hw,'coefficientF'), cfg.hw.coefficientF = 10; end
if ~isfield(cfg.hw,'coefficientW'), cfg.hw.coefficientW = 11; end
% AGC power is measured in squared ADC codes across I and Q.
if ~isfield(cfg.hw,'agcTargetCodePower'), cfg.hw.agcTargetCodePower = 40; end
if ~isfield(cfg.hw,'agcStepDb'), cfg.hw.agcStepDb = 0.5; end
if ~isfield(cfg.hw,'agcMinCommand'), cfg.hw.agcMinCommand = -48; end
if ~isfield(cfg.hw,'agcMaxCommand'), cfg.hw.agcMaxCommand = 48; end
if ~isfield(cfg.hw,'agcBlockSamples'), cfg.hw.agcBlockSamples = 1024; end
if ~isfield(cfg.hw,'strict'), cfg.hw.strict = false; end
if ~isfield(cfg.hw,'fullPrecisionFIR'), cfg.hw.fullPrecisionFIR = true; end
if ~isfield(cfg.hw,'viterbiScale'), cfg.hw.viterbiScale = 32; end
if ~isfield(cfg.hw,'rakeFullPrecision'), cfg.hw.rakeFullPrecision = true; end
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
% Searcher narrows the PN product to mfOut, accumulates Nc chips, then
% shifts the coherent sum by 11 on the mfOut grid before energy detection.
w.searchCoherent = struct('I',g.searchAcc.I,'F',g.searchAcc.F,'W',g.searchAcc.W);
w.searchScaled = struct('I',g.mfOut.I,'F',g.mfOut.F,'W',g.mfOut.W);
w.searchSquareFull = struct('I',2*g.mfOut.I+1,'F',2*g.mfOut.F,'W',2*g.mfOut.W+1);
w.searchEnergy = struct('I',g.searchEnergy.I,'F',g.searchEnergy.F,'W',g.searchEnergy.W);
w.pilotAccumulator = struct('I',18,'F',g.mfOut.F,'W',18+g.mfOut.F);
w.rakeAccumulator = struct('I',g.mfOut.I+6, 'F',g.mfOut.F, ...
    'W',g.mfOut.W+6);
w.rakeProduct = struct('F',g.rakeCombine.F+g.pilotH.F, ...
    'W',g.rakeCombine.W+g.pilotH.W+1);
w.rakeProduct.I = w.rakeProduct.W-w.rakeProduct.F;
w.rakeProductSum = struct('F',w.rakeProduct.F,'W',w.rakeProduct.W+1, ...
    'I',w.rakeProduct.I+1);
end
