function [y,state] = streaming_agc(x,cfg)
% Causal block AGC with a quantised VGA gain command.
x = x(:);
if isfield(cfg,'adcHook') && ~isempty(cfg.adcHook)
    adc = cfg.adcHook(x);
else
    adc = x;
end
adc = adc(:);
assert(numel(adc)==numel(x),'ADC hook changed the sample count.');
block = cfg.agcBlockSamples;
gainDb = 0;
y = zeros(size(adc));
gainTrace = zeros(size(adc));
powerTrace = zeros(ceil(numel(adc)/block),1);
gainBlocks = zeros(size(powerTrace));
holdBlock = inf;
if isfield(cfg,'agcHoldAfterPrefix') && cfg.agcHoldAfterPrefix
    holdBlock = ceil(cfg.streamingPrefixChips*cfg.samplesPerChip/block);
end
for first = 1:block:numel(adc)
    last = min(first+block-1,numel(adc));
    gain = 10^(gainDb/20);
    y(first:last) = gain*adc(first:last);
    gainTrace(first:last) = gainDb;
    p = mean(abs(y(first:last)).^2);
    b = 1 + floor((first-1)/block);
    powerTrace(b) = p;
    gainBlocks(b) = gainDb;
    if p > 0 && b <= holdBlock
        errorDb = 10*log10(cfg.agcTargetPower/p);
        if abs(errorDb) >= cfg.agcStepDb/2
            gainDb = gainDb + cfg.agcStepDb*sign(errorDb);
            gainDb = min(max(gainDb,cfg.agcMinGainDb),cfg.agcMaxGainDb);
        end
    end
end
state = struct();
state.gainDb = gainTrace;
state.gainBlocksDb = gainBlocks;
state.powerBlocks = powerTrace;
state.finalGainDb = gainDb;
state.blockSamples = block;
state.targetPower = cfg.agcTargetPower;
% Attribution mode used by R1 review: run the causal loop to convergence,
% then hold the gain measured at the end of the pilot-only window.
if isfield(cfg,'agcMode') && strcmp(cfg.agcMode,'frozen')
    freezeBlock = min(numel(gainBlocks), ...
        max(1,ceil(cfg.streamingPrefixChips*cfg.samplesPerChip/block)));
    freezeDb = gainBlocks(freezeBlock);
    y(:) = 10^(freezeDb/20)*adc;
    gainTrace(:) = freezeDb;
    gainBlocks(:) = freezeDb;
    state.gainDb = gainTrace;
    state.gainBlocksDb = gainBlocks;
    state.finalGainDb = freezeDb;
    powerTrace = zeros(size(powerTrace));
    for b = 1:numel(powerTrace)
        first = (b-1)*block+1;
        last = min(b*block,numel(adc));
        powerTrace(b) = mean(abs(y(first:last)).^2);
    end
    state.powerBlocks = powerTrace;
end
% Four consecutive in-band detector blocks define convergence.
inBand = abs(10*log10(max(powerTrace,eps)/cfg.agcTargetPower)) <= cfg.agcStepDb;
run = conv(double(inBand),ones(4,1),'valid');
idx = find(run>=4,1,'first');
if isempty(idx)
    state.convergenceSamples = NaN;
else
    state.convergenceSamples = (idx+3)*block;
end
tail = max(1,ceil(0.75*numel(gainBlocks))):numel(gainBlocks);
state.steadyGainRippleDb = std(gainBlocks(tail));
end
