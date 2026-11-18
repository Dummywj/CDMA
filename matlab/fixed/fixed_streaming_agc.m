function [y,state] = fixed_streaming_agc(x,cfg)
%FIXED_STREAMING_AGC Analog VGA followed by a 5-bit integer ADC.
% The detector sees only integer ADC codes.  The gain command is an integer
% number of cfg.hw.agcStepDb steps, and the analog gain is held for a block.
x = x(:);
g = cfg.hw.groups.adcCode;
block = cfg.hw.agcBlockSamples;
step = cfg.hw.agcStepDb;
command = 0;
y = zeros(size(x));
codes = zeros(size(x));
gainCommand = zeros(size(x));
powerBlocks = zeros(ceil(numel(x)/block),1);
commandBlocks = zeros(size(powerBlocks));
satCount = 0;
holdBlock = inf;
if isfield(cfg,'agcHoldAfterPrefix') && cfg.agcHoldAfterPrefix
    holdBlock = ceil(cfg.streamingPrefixChips*cfg.samplesPerChip/block);
end
lo = -double(g.signed) * 2^(g.W-double(g.signed));
hi = 2^(g.W-double(g.signed))-1;
for first = 1:block:numel(x)
    last = min(first+block-1,numel(x));
    gainDb = command*step;
    gain = 10^(gainDb/20);
    v = gain*x(first:last);
    raw = v*2^g.F;
    satCount = satCount + nnz(real(raw)<lo | real(raw)>hi) + ...
        nnz(imag(raw)<lo | imag(raw)>hi);
    code = fx_node(v,g,['adc.code.block' num2str(1+floor((first-1)/block))]);
    q = code.q;
    codes(first:last) = double(q)*2^-g.F;
    y(first:last) = codes(first:last);
    gainCommand(first:last) = command;
    b = 1+floor((first-1)/block);
    p = sum(real(q).^2+imag(q).^2);
    powerBlocks(b) = p/max(1,numel(q));
    commandBlocks(b) = command;
    upper = cfg.hw.agcTargetCodePower*10^(step/10);
    lower = cfg.hw.agcTargetCodePower*10^(-step/10);
    if b <= holdBlock && powerBlocks(b) > upper
        command = max(cfg.hw.agcMinCommand,command-1);
    elseif b <= holdBlock && powerBlocks(b) < lower
        command = min(cfg.hw.agcMaxCommand,command+1);
    end
end
state = struct('gainCommand',gainCommand,'gainCommandBlocks',commandBlocks, ...
    'gainDb',gainCommand*step,'powerBlocks',powerBlocks, ...
    'targetCodePower',cfg.hw.agcTargetCodePower,'stepDb',step, ...
    'blockSamples',block,'adcCodes',codes,'saturationCount',satCount, ...
    'finalCommand',command);
state.clippingRate = satCount/(2*numel(x));
end
