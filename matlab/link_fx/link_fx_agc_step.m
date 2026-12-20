function [y, gainSymbols, blockGainsDb, state, probes] = link_fx_agc_step(x, state, cfg, frozen)
% Streaming analog VGA (float) -> ADC quantiser -> digital AGC power detector & loop.
% When hwFriendly=true or cfg.fixed.AGC=true, replaces log10/div with two constant
% energy-threshold comparators and an integer gain index.
if nargin < 4, frozen = false; end
x = x(:);
N = numel(x);
block = cfg.agcBlockSamples;
numBlocks = N / block;
assert(mod(N, block) == 0, 'Frame sample count must be a multiple of agcBlockSamples.');

useFxAdc = cfg.fixed.ADC;
useFxAgc = cfg.fixed.AGC;
useHwAgc = cfg.hwFriendly || useFxAgc;

minIdx = round(cfg.agcMinGainDb / cfg.agcStepDb);
maxIdx = round(cfg.agcMaxGainDb / cfg.agcStepDb);
if ~isfield(state, 'gainIdx')
    state.gainIdx = round(state.gainDb / cfg.agcStepDb);
end
gainIdx = state.gainIdx;
gainDb = state.gainDb;

% Precompute ADC and AGC fixed-point formats and thresholds once per frame.
if useFxAdc
    fAdc = fixed_fmt(cfg, 'adc.out', cfg.fx.signal);
end
if useFxAgc
    fDet = fixed_fmt(cfg, 'agc.detector', cfg.fx.agcDetector);
    fSq  = fixed_fmt(cfg, 'agc.sq',       cfg.fx.energy);
    fAcc = fixed_fmt(cfg, 'agc.acc',      cfg.fx.energy);
    fThL = fixed_fmt(cfg, 'agc.threshLo', cfg.fx.energy);
    fThH = fixed_fmt(cfg, 'agc.threshHi', cfg.fx.energy);
    segLen = cfg.receiver.agcSegmentSamples;
    terms = block / max(1, segLen);
    tLoFx = fx_node(terms * cfg.agcTargetPower * 10^(-cfg.agcStepDb / 20), fThL, 'agc.threshLo');
    tHiFx = fx_node(terms * cfg.agcTargetPower * 10^(+cfg.agcStepDb / 20), fThH, 'agc.threshHi');
    assert(fAcc.F == fThL.F && fAcc.F == fThH.F, 'agc.acc and thresholds must share binary point F.');
elseif useHwAgc
    tLo = block * cfg.agcTargetPower * 10^(-cfg.agcStepDb / 20);
    tHi = block * cfg.agcTargetPower * 10^(+cfg.agcStepDb / 20);
end

y = complex(zeros(N, 1));
blockGainsDb = zeros(numBlocks, 1);
blockGainsLin = zeros(numBlocks, 1);
hasAdcHook = ~useFxAdc && ~isempty(cfg.adcHook);

recRanges = cfg.recordRanges;
if recRanges
    blkEnergyTrace = zeros(numBlocks, 1);
    blkSqMax = 0;
end

for b = 1:numBlocks
    i1 = (b - 1) * block + 1;
    i2 = b * block;
    % Analog VGA (always float, applied before ADC).
    if useHwAgc
        gainDb = gainIdx * cfg.agcStepDb;
    end
    gainLin = 10^(gainDb / 20);
    segAnalog = gainLin * x(i1:i2);

    % ADC quantiser boundary.
    if useFxAdc
        segFx = fx_node(segAnalog, fAdc, 'adc.out');
        seg = double(segFx);
    elseif hasAdcHook
        seg = cfg.adcHook(segAnalog);
    else
        seg = segAnalog;
    end

    y(i1:i2) = seg;
    blockGainsDb(b) = gainDb;
    blockGainsLin(b) = gainLin;

    % Digital AGC power detector & loop decision.
    if ~frozen
        if useFxAgc
            detFx = fx_node(seg, fDet, 'agc.detector');
            sqFx = fx_abs2(detFx, fSq, 'agc.sq');
            if segLen
                partial = fx_acc(reshape(sqFx, segLen, []), fx_fmt(fAcc.W, fSq.F), 'agc.partial', 1, 'fast');
                inc = fx_shift(partial, -log2(segLen), fAcc, 'agc.segment');
                eBlkFx = fx_acc(inc, fAcc, 'agc.acc', 2, 'fast');
            else
                eBlkFx = fx_acc(sqFx, fAcc, 'agc.acc', 1, 'fast');
            end
            if recRanges
                blkEnergyTrace(b) = double(eBlkFx);
                blkSqMax = max(blkSqMax, max(abs(double(sqFx))));
            end
            if eBlkFx.q > 0 || (segLen && any(sqFx.q > 0))
                if eBlkFx.q <= tLoFx.q
                    gainIdx = min(gainIdx + 1, maxIdx);
                elseif eBlkFx.q >= tHiFx.q
                    gainIdx = max(gainIdx - 1, minIdx);
                end
            end
            gainDb = gainIdx * cfg.agcStepDb;
        elseif useHwAgc
            sq = real(seg).^2 + imag(seg).^2;
            eBlk = sum(sq);
            if recRanges
                blkEnergyTrace(b) = eBlk;
                blkSqMax = max(blkSqMax, max(sq));
            end
            if eBlk > 0
                if eBlk <= tLo
                    gainIdx = min(gainIdx + 1, maxIdx);
                elseif eBlk >= tHi
                    gainIdx = max(gainIdx - 1, minIdx);
                end
            end
            gainDb = gainIdx * cfg.agcStepDb;
        else
            p = mean(real(seg).^2 + imag(seg).^2);
            if p > 0
                errDb = 10 * log10(cfg.agcTargetPower / p);
                if abs(errDb) >= cfg.agcStepDb / 2
                    gainDb = gainDb + cfg.agcStepDb * sign(errDb);
                    gainDb = min(max(gainDb, cfg.agcMinGainDb), cfg.agcMaxGainDb);
                end
            end
            gainIdx = round(gainDb / cfg.agcStepDb);
        end
    end
end

state.gainIdx = gainIdx;
state.gainDb = gainDb;

samplesPerSymbol = 64 * cfg.samplesPerChip;
if mod(block, samplesPerSymbol) == 0
    symsPerBlock = block / samplesPerSymbol;
    gainSymbols = repelem(blockGainsLin, symsPerBlock);
else
    symCenters = floor(samplesPerSymbol/2) + 1 : samplesPerSymbol : N;
    blockIdx = floor((symCenters - 1) / block) + 1;
    gainSymbols = blockGainsLin(blockIdx);
end

probes = struct();
if recRanges
    probes.agcEnergy = blkEnergyTrace;
    probes.agcSqMax = blkSqMax;
end
end
