function [y, gainSymbols, blockGainsDb, state] = link_agc_step(x, state, cfg, frozen)
% Continuous causal block-power AGC with quantised VGA gain step (never freezes
% unless frozen=true is passed for an ablation). Carries state.gainDb across frames.
if nargin < 4, frozen = false; end
x = x(:);
N = numel(x);
block = cfg.agcBlockSamples;
numBlocks = N / block;
assert(mod(N, block) == 0, 'Frame sample count must be a multiple of agcBlockSamples.');

gainDb = state.gainDb;
y = complex(zeros(N, 1));
blockGainsDb = zeros(numBlocks, 1);
blockGainsLin = zeros(numBlocks, 1);
hasAdc = ~isempty(cfg.adcHook);

for b = 1:numBlocks
    i1 = (b - 1) * block + 1;
    i2 = b * block;
    gainLin = 10^(gainDb / 20);
    seg = gainLin * x(i1:i2);
    if hasAdc
        seg = cfg.adcHook(seg);
    end
    y(i1:i2) = seg;
    blockGainsDb(b) = gainDb;
    blockGainsLin(b) = gainLin;

    if ~frozen
        p = mean(real(seg).^2 + imag(seg).^2);
        if p > 0
            errDb = 10 * log10(cfg.agcTargetPower / p);
            if abs(errDb) >= cfg.agcStepDb / 2
                gainDb = gainDb + cfg.agcStepDb * sign(errDb);
                gainDb = min(max(gainDb, cfg.agcMinGainDb), cfg.agcMaxGainDb);
            end
        end
    end
end

state.gainDb = gainDb;
% Map block linear gains to symbol rate (samplesPerSymbol = 64 * osr = 256).
samplesPerSymbol = 64 * cfg.samplesPerChip;
if mod(block, samplesPerSymbol) == 0
    symsPerBlock = block / samplesPerSymbol;
    gainSymbols = repelem(blockGainsLin, symsPerBlock);
else
    symCenters = floor(samplesPerSymbol/2) + 1 : samplesPerSymbol : N;
    blockIdx = floor((symCenters - 1) / block) + 1;
    gainSymbols = blockGainsLin(blockIdx);
end
end
