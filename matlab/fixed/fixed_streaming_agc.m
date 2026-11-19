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
overRe = false(size(x));
overIm = false(size(x));
holdBlock = inf;
if isfield(cfg,'agcHoldAfterPrefix') && cfg.agcHoldAfterPrefix
    holdBlock = ceil(cfg.streamingPrefixChips*cfg.samplesPerChip/block);
end
lo = -double(g.signed) * 2^(g.W-double(g.signed));
hi = 2^(g.W-double(g.signed))-1;
upper = cfg.hw.agcTargetCodePower*10^(step/10);
lower = cfg.hw.agcTargetCodePower*10^(-step/10);
for first = 1:block:numel(x)
    last = min(first+block-1,numel(x));
    gainDb = command*step;
    gain = 10^(gainDb/20);
    v = gain*x(first:last);
    raw = v*2^g.F;
    satCount = satCount + nnz(real(raw)<lo | real(raw)>hi) + ...
        nnz(imag(raw)<lo | imag(raw)>hi);
    qr = adc_round(real(raw),g.round);
    qi = adc_round(imag(raw),g.round);
    overRe(first:last) = qr<lo | qr>hi;
    overIm(first:last) = qi<lo | qi>hi;
    if strcmp(g.overflow,'wrap')
        q = complex(mod(qr-lo,2^g.W)+lo,mod(qi-lo,2^g.W)+lo);
    else
        q = complex(min(max(qr,lo),hi),min(max(qi,lo),hi));
    end
    codes(first:last) = double(q)*2^-g.F;
    y(first:last) = codes(first:last);
    gainCommand(first:last) = command;
    b = 1+floor((first-1)/block);
    p = sum(real(q).^2+imag(q).^2);
    sampleCount = numel(q);
    powerBlocks(b) = p/sampleCount;
    commandBlocks(b) = command;
    % These two integer thresholds can be preloaded for each block length.
    if b <= holdBlock && p > floor(sampleCount*upper)
        command = max(cfg.hw.agcMinCommand,command-1);
    elseif b <= holdBlock && p < ceil(sampleCount*lower)
        command = min(cfg.hw.agcMaxCommand,command+1);
    end
end
fx_log('record','adc.code.re',overRe);
fx_log('record','adc.code.im',overIm);
fx_trace('record','adc.code.re',real(codes));
fx_trace('record','adc.code.im',imag(codes));
state = struct('gainCommand',gainCommand,'gainCommandBlocks',commandBlocks, ...
    'gainDb',gainCommand*step,'powerBlocks',powerBlocks, ...
    'targetCodePower',cfg.hw.agcTargetCodePower,'stepDb',step, ...
    'blockSamples',block,'adcCodes',codes,'saturationCount',satCount, ...
    'finalCommand',command);
state.clippingRate = satCount/(2*numel(x));
end

function q = adc_round(x,mode)
q = floor(x);
fraction = x-q;
switch mode
    case 'round'
        q = q + (fraction>=0.5);
    case 'convergent'
        q = q + (fraction>0.5 | (fraction==0.5 & mod(q,2)~=0));
end
end
