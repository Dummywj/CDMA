function out = link_fx_run(cfg)
% Continuous streaming fixed-point / float CDMA link simulation (stage 9).
% Supports independent per-stage float/fixed switches (Req 1), streaming/causal
% execution (Req 2), hardware-friendly forms (Req 3), own fixed terminated
% Viterbi (Req 4), sync-channel hooks (Req 5), and bit-true integer arithmetic (Req 6).
tStart = tic;
osr = cfg.samplesPerChip;
nChips = cfg.chipsPerFrame;          % 24576
nSyms = cfg.symbolsPerFrame;         % 384
nSamp = cfg.samplesPerFrame;         % 98304
nBits = cfg.payloadPerFrame;         % 184/88/40 (tail on) or 192/96/48 (off)
nTotal = nBits + cfg.tailBitCount;   % 192/96/48
maxDelay = cfg.searchWindowStartSamples + cfg.searchWindowLengthSamples - 1;
groupDelay = cfg.matchFilterGroupDelay;
pnLen = numel(cfg.shortPn);          % 32768
syncLen = numel(cfg.syncWave);       % 98304
taps = cfg.matchFilterTaps(:);

if strcmp(cfg.pilotFilterMode, 'ma_sym')
    D = (cfg.pilotFilterLen - 1) / 2;
else
    D = 0;
end
extraRxFrames = ceil((D + 1) / nSyms);
totalMeasureFrames = cfg.startupFrames + cfg.measureFrames;
totalTxFrames = totalMeasureFrames + extraRxFrames + 1;

% Noise variance per 4x complex sample (identical to link_run.m).
ebChipFactor = cfg.chipRate / (nBits / cfg.frameSeconds);
trafficAmpEff = cfg.trafficAmplitudeEff;
noiseVar = (trafficAmpEff * cfg.txScale)^2 * ebChipFactor / 10^(cfg.EbNoDb / 10);

% Independent RNG streams (identical seeds to link_run.m).
bitStream = RandStream('mt19937ar', 'Seed', cfg.seed);
noiseStream = RandStream('mt19937ar', 'Seed', cfg.seed + 100000);

% Carried Tx & Channel states.
txFirState = zeros(numel(taps) - 1, 1);
txFxFirState = [];
txDelayBuf = complex(zeros(maxDelay, 1));
fadingState = link_fading_init(cfg);
hInit = fadingState.lastGridH(:).';
agcState = struct('gainDb', 0, 'gainIdx', 0);
mfFirState = zeros(numel(taps) - 1, 1);
mfFxFirState = [];
mfQueue = complex(zeros(0, 1));
groupDelayTrimmed = false;

% Explicit time reference state (Req 5a).
timingState = cfg.timingInit;

% Carried Receiver states.
maxF = cfg.maxFingers;
searchState = struct('sweepCount', 0, 'avgEnergy', [], 'avgEnergyFx', [], ...
    'fingerDelays', zeros(maxF, 1), ...
    'fingerActive', false(maxF, 1), ...
    'fingerChanged', false(maxF, 1));

% Per-finger pilot filter states.
useHwPilot = strcmp(cfg.pilotFilterMode, 'ma_sym') && (cfg.hwFriendly || cfg.fixed.Pilot);
maState = [];
maBuf = complex(zeros(0, maxF));
maSegBuf = zeros(0, maxF);
iirH = complex(zeros(1, maxF));
iirInit = false(1, maxF);
fingerSegId = zeros(1, maxF);

% Symbol-level queues.
yPilotQueue = complex(zeros(0, maxF));
hHatQueue = complex(zeros(0, maxF));
zTrafficQueue = complex(zeros(0, maxF));
segIdQueue = zeros(0, maxF);
activeQueue = false(0, maxF);

% Precomputed Tx fixed constants (Req 3 item 1: absorb txScale/sqrt(2) into amplitudes).
if cfg.fixed.Tx
    fSig = fixed_fmt(cfg, 'tx.composite', cfg.fx.signal);
    fSum12 = fixed_fmt(cfg, 'tx.sum12', cfg.fx.signal);
    fPnOut = fixed_fmt(cfg, 'tx.pnOut', cfg.fx.signal);
    invSqrt2 = 1 / sqrt(2);
    txPilotAmpFx   = fx_node(cfg.txScale * cfg.pilotAmplitude * invSqrt2, fixed_fmt(cfg, 'tx.pilotAmp', cfg.fx.coef), 'tx.pilotAmp');
    txSyncAmpFx    = fx_node(cfg.txScale * cfg.syncAmplitude * invSqrt2,  fixed_fmt(cfg, 'tx.syncAmp',  cfg.fx.coef), 'tx.syncAmp');
    txTrafficAmpFx = fx_node(cfg.txScale * trafficAmpEff * invSqrt2,      fixed_fmt(cfg, 'tx.trafficAmp', cfg.fx.coef), 'tx.trafficAmp');
end

% Configurable Walsh despreading list (Req 5c).
walshCodes = cfg.fingerWalshCodes;
walshScales = cfg.fingerWalshScales;
numWalsh = size(walshCodes, 2);
idxPilotCh = find(strcmp(cfg.fingerWalshNames, 'pilot'), 1);
idxTrafficCh = find(strcmp(cfg.fingerWalshNames, 'traffic'), 1);
assert(~isempty(idxPilotCh) && ~isempty(idxTrafficCh), ...
    'fingerWalshNames must include pilot and traffic.');

% Queues of transmitted bits and genie channel gains.
txBitsStore = zeros(nBits, totalTxFrames);
genieHStore = complex(zeros(nSyms, numel(cfg.pathDelays), totalTxFrames));
agcGainStore = zeros(nSyms, totalTxFrames);
agcTraceBlocks = zeros(nSamp / cfg.agcBlockSamples, totalTxFrames);
powerProfileBlocks = zeros(nSamp / cfg.agcBlockSamples, totalTxFrames);

% Metrics storage.
trackFrameErr = zeros(totalMeasureFrames, 1);
genieFrameErr = zeros(totalMeasureFrames, 1);
trackBitPosErr = zeros(nBits, 1);
genieBitPosErr = zeros(nBits, 1);
fingerDelaysTrace = zeros(totalMeasureFrames, maxF);
fingerActiveTrace = false(totalMeasureFrames, maxF);
reassignmentCount = 0;
rxFrameIdx = 0;
decodedFrameIdx = 0;

% Optional probe and range recorders.
recProbes = cfg.recordProbes;
recRanges = cfg.recordRanges;
recSoftAll = cfg.recordSoftAll;
probes = struct();
if recRanges
    ranges = init_range_tracker();
end
if recSoftAll
    softAllStore = zeros(2 * nTotal, cfg.measureFrames);
    txBitsMeasStore = zeros(nBits, cfg.measureFrames);
end

for txIdx = 1:totalTxFrames
    % --- 1. Continuous Transmitter ---
    bits = double(rand(bitStream, nBits, 1) >= 0.5);
    txBitsStore(:, txIdx) = bits;

    if cfg.tailBits
        encInput = [bits; zeros(cfg.tailBitCount, 1)];
    else
        encInput = bits;
    end
    enc = convenc(encInput, cfg.trellis);
    if cfg.rateRepetition > 1
        enc = repelem(enc, cfg.rateRepetition);
    end
    interleaved = enc(cfg.trafficPermutation);
    trafficChips = kron(1 - 2*interleaved, cfg.trafficWalsh);

    chipStartTx = (txIdx - 1) * nChips;
    syncIdx = mod(chipStartTx + (0:nChips-1).', syncLen) + 1;
    pnIdx = mod(chipStartTx + (0:nChips-1).', pnLen) + 1;

    if cfg.fixed.Tx
        % Pure sign selection on pre-scaled amplitudes + sign-only PN (zero multipliers).
        sSync = cfg.syncWaveUnit(syncIdx);
        pVec = fx_value(repmat(txPilotAmpFx.q, nChips, 1), txPilotAmpFx.fmt, txPilotAmpFx.bound);
        sVec = fx_value(txSyncAmpFx.q * sSync, txSyncAmpFx.fmt, txSyncAmpFx.bound);
        tVec = fx_value(txTrafficAmpFx.q * trafficChips, txTrafficAmpFx.fmt, txTrafficAmpFx.bound);
        sum12 = fx_add(pVec, sVec, fSum12, 'tx.sum12');
        compFx = fx_add(sum12, tVec, fSig, 'tx.composite');
        pnI = cfg.shortPnI(pnIdx);
        pnQ = cfg.shortPnQ(pnIdx);
        txChipsFx = fx_quant(fx_value(complex(compFx.q .* pnI, compFx.q .* pnQ), fSig, compFx.bound), fPnOut, 'tx.pnOut');
        txChips = double(txChipsFx);
        if recRanges
            ranges = update_range(ranges, 'tx.composite', double(compFx));
            ranges = update_range(ranges, 'tx.pnOut', txChips);
        end
    else
        composite = cfg.pilotAmplitude + cfg.syncWave(syncIdx) + trafficAmpEff * trafficChips;
        txChips = cfg.txScale * composite .* cfg.shortPn(pnIdx);
        if recRanges
            ranges = update_range(ranges, 'tx.composite', cfg.txScale * composite / sqrt(2));
            ranges = update_range(ranges, 'tx.pnOut', txChips);
        end
    end

    stuffed = complex(zeros(nSamp, 1));
    stuffed(1:osr:nSamp) = txChips;
    if cfg.fixed.TxFIR
        [txWave, txFxFirState] = link_fx_fir(stuffed, txFxFirState, taps, cfg, 'txfir');
    else
        [txWave, txFirState] = filter(taps, 1, stuffed, txFirState);
    end
    if recRanges
        ranges = update_range(ranges, 'txfir.out', txWave);
    end
    if recProbes && txIdx == cfg.startupFrames + 1
        probes.txChips = txChips;
        probes.txWave = txWave;
    end

    % --- 2. Analog Continuous Multipath Channel + AWGN (Always Float) ---
    [hSamp, hSym, fadingState] = link_fading_step(fadingState, nSamp, 64 * osr);
    genieHStore(:, :, txIdx) = hSym;

    txExt = [txDelayBuf; txWave];
    chanWave = complex(zeros(nSamp, 1));
    for p = 1:numel(cfg.pathDelaySamples)
        tau = cfg.pathDelaySamples(p);
        delayed = txExt(maxDelay - tau + (1:nSamp));
        chanWave = chanWave + hSamp(:, p) .* delayed;
    end
    txDelayBuf = txWave(end - maxDelay + 1 : end);

    if cfg.noiseEnabled
        noise = sqrt(noiseVar / 2) * complex(randn(noiseStream, nSamp, 1), randn(noiseStream, nSamp, 1));
        chanWave = chanWave + noise;
    end

    pwrScaleSym = ones(nSyms, 1);
    if ~isempty(cfg.powerProfileFn)
        nBlk = nSamp / cfg.agcBlockSamples;
        blkDur = cfg.frameSeconds / nBlk;
        tBlk = ((txIdx - 1) * nBlk + (0:nBlk-1).' + 0.5) * blkDur;
        pDb = cfg.powerProfileFn(tBlk);
        pDb = pDb(:);
        powerProfileBlocks(:, txIdx) = pDb;
        pLin = 10.^(pDb / 20);
        for b = 1:nBlk
            i1 = (b - 1) * cfg.agcBlockSamples + 1;
            i2 = b * cfg.agcBlockSamples;
            chanWave(i1:i2) = pLin(b) * chanWave(i1:i2);
        end
        samplesPerSymbol = 64 * osr;
        if mod(cfg.agcBlockSamples, samplesPerSymbol) == 0
            pwrScaleSym = repelem(pLin, cfg.agcBlockSamples / samplesPerSymbol);
        else
            symCenters = floor(samplesPerSymbol/2) + 1 : samplesPerSymbol : nSamp;
            pwrScaleSym = pLin(floor((symCenters - 1) / cfg.agcBlockSamples) + 1);
        end
    end

    % --- 3. Analog VGA -> ADC -> Digital AGC -> Rx Matched Filter ---
    agcFrozen = cfg.freezeAgcAfterStartup && (txIdx > cfg.startupFrames);
    [adcWave, gainSym, blockGainsDb, agcState, agcPrb] = link_fx_agc_step(chanWave, agcState, cfg, agcFrozen);
    agcGainStore(:, txIdx) = gainSym .* pwrScaleSym;
    agcTraceBlocks(:, txIdx) = blockGainsDb;

    if cfg.fixed.MF
        [mfRaw, mfFxFirState] = link_fx_fir(adcWave, mfFxFirState, taps, cfg, 'mf');
    else
        [mfRaw, mfFirState] = filter(taps, 1, adcWave, mfFirState);
    end
    if recRanges
        ranges = update_range(ranges, 'adc.out', adcWave);
        ranges = update_range(ranges, 'agc.acc', agcPrb.agcEnergy);
        ranges = update_range(ranges, 'agc.sq', agcPrb.agcSqMax);
        ranges = update_range(ranges, 'mf.out', mfRaw);
    end
    if recProbes && txIdx == cfg.startupFrames + 1
        probes.adcWave = adcWave;
        probes.mfRaw = mfRaw;
        probes.agcBlockGainsDb = blockGainsDb;
    end

    mfQueue = [mfQueue; mfRaw]; %#ok<AGROW>
    if ~groupDelayTrimmed
        mfQueue = mfQueue(groupDelay + 1 : end);
        groupDelayTrimmed = true;
    end

    % --- 4. Process Aligned Rx Frame(s) ---
    while numel(mfQueue) >= nSamp + maxDelay && rxFrameIdx < totalMeasureFrames + extraRxFrames
        rxFrameIdx = rxFrameIdx + 1;
        rxFrame = mfQueue(1 : nSamp + maxDelay);
        mfQueue = mfQueue(nSamp + 1 : end);

        % Explicit time reference state (Req 5a).
        pnPhaseRx = double(mod(timingState.pnPhase + timingState.frameOffsetChips, int64(pnLen)));
        pnRxIdx = mod(pnPhaseRx + (0:nChips-1).', pnLen) + 1;
        pnConj = conj(cfg.shortPn(pnRxIdx));
        pnI = cfg.shortPnI(pnRxIdx);
        pnQ = cfg.shortPnQ(pnRxIdx);

        curDelays = searchState.fingerDelays;
        curActive = searchState.fingerActive;
        if rxFrameIdx <= totalMeasureFrames
            fingerDelaysTrace(rxFrameIdx, :) = curDelays.';
            fingerActiveTrace(rxFrameIdx, :) = curActive.';
        end

        % Configurable multi-Walsh finger despreading (Req 5c).
        [walshOut, desMax, pilAccMax, rkAccMax] = finger_despread( ...
            rxFrame, curDelays, curActive, pnConj, pnI, pnQ, walshCodes, walshScales, ...
            idxPilotCh, idxTrafficCh, osr, nChips, nSyms, cfg);
        yPilot = walshOut(:, :, idxPilotCh);
        zTraffic = walshOut(:, :, idxTrafficCh);
        if recProbes && rxFrameIdx == cfg.startupFrames + 1
            probes.yPilot = yPilot;
        end

        if recRanges
            if any(curActive)
                ranges = update_range(ranges, 'finger.despread', desMax);
                ranges = update_range(ranges, 'pilot.acc', pilAccMax);
                ranges = update_range(ranges, 'pilot.sym', yPilot(:, curActive));
                ranges = update_range(ranges, 'rake.acc', rkAccMax);
                ranges = update_range(ranges, 'rake.sym', zTraffic(:, curActive));
            end
        end

        segMat = repmat(fingerSegId, nSyms, 1);
        actMat = repmat(curActive.', nSyms, 1);
        zTrafficQueue = [zTrafficQueue; zTraffic]; %#ok<AGROW>
        activeQueue = [activeQueue; actMat]; %#ok<AGROW>

        if useHwPilot
            % Streaming O(1) two-accumulator symmetric MA (/128).
            [hHatNew, maState, maAccMax] = link_fx_pilot_ma(yPilot, segMat, actMat, maState, cfg);
            hHatQueue = [hHatQueue; hHatNew]; %#ok<AGROW>
            if recRanges && maAccMax > 0
                ranges = update_range(ranges, 'pilot.maAcc', maAccMax);
            end
        else
            yPilotQueue = [yPilotQueue; yPilot]; %#ok<AGROW>
            segIdQueue = [segIdQueue; segMat]; %#ok<AGROW>
        end

        % Decode aligned frame(s) once D future symbols have been processed.
        readyCond = (useHwPilot && size(hHatQueue, 1) >= nSyms) || ...
                    (~useHwPilot && size(zTrafficQueue, 1) >= nSyms + D);
        while readyCond && decodedFrameIdx < totalMeasureFrames
            decodedFrameIdx = decodedFrameIdx + 1;
            zFrame = zTrafficQueue(1:nSyms, :);
            actFrame = activeQueue(1:nSyms, :);

            if useHwPilot
                hHat = hHatQueue(1:nSyms, :);
                hHatQueue = hHatQueue(nSyms + 1 : end, :);
            else
                [hHat, maBuf, maSegBuf, iirH, iirInit] = legacy_pilot_filter( ...
                    yPilotQueue, segIdQueue, actFrame, maBuf, maSegBuf, iirH, iirInit, nSyms, D, cfg);
                yPilotQueue = yPilotQueue(nSyms + 1 : end, :);
                segIdQueue = segIdQueue(nSyms + 1 : end, :);
            end
            zTrafficQueue = zTrafficQueue(nSyms + 1 : end, :);
            activeQueue = activeQueue(nSyms + 1 : end, :);

            if recRanges && any(actFrame(:))
                ranges = update_range(ranges, 'pilot.hHat', hHat(actFrame));
            end

            % Unnormalised MRC: soft = Re(sum_k conj(hHat_k) * z_k).
            if cfg.fixed.Rake
                fRkSym = fixed_fmt(cfg, 'rake.sym', cfg.fx.signal);
                fWgt = fixed_fmt(cfg, 'rake.weighted', cfg.fx.signal);
                fMrc = fixed_fmt(cfg, 'rake.mrc', cfg.fx.acc);
                fSoft = fixed_fmt(cfg, 'rake.soft', cfg.fx.soft);
                hFx = fx_node(hHat .* actFrame, fixed_fmt(cfg, 'pilot.hHat', cfg.fx.signal), 'pilot.hHat');
                zFx = fx_node(zFrame .* actFrame, fRkSym, 'rake.sym');
                wFx = fx_cmul(conj(hFx), zFx, fWgt, 'rake.weighted');
                wRe = fx_value(real(wFx.q), fWgt, wFx.bound);
                mrcFx = fx_acc(wRe, fMrc, 'rake.mrc', 2, 'fast');
                softFx = fx_quant(mrcFx, fSoft, 'rake.soft');
                soft = double(softFx);
                if recRanges
                    ranges = update_range(ranges, 'rake.weighted', double(wFx));
                    ranges = update_range(ranges, 'rake.mrc', double(mrcFx));
                end
            else
                soft = real(sum(conj(hHat) .* zFrame .* actFrame, 2));
                if recRanges
                    ranges = update_range(ranges, 'rake.mrc', soft);
                end
            end

            if any(actFrame(:))
                [decBits, softComb] = link_fx_decode_frame(soft, nTotal, nBits, cfg);
            else
                decBits = zeros(nBits, 1);
                softComb = zeros(2 * nTotal, 1);
            end
            if recRanges
                ranges = update_range(ranges, 'rake.soft', softComb);
            end
            if recSoftAll && decodedFrameIdx > cfg.startupFrames
                mIdx = decodedFrameIdx - cfg.startupFrames;
                softAllStore(:, mIdx) = softComb;
                txBitsMeasStore(:, mIdx) = txBitsStore(:, decodedFrameIdx);
            end
            if recProbes && decodedFrameIdx == cfg.startupFrames + 1
                probes.hHat = hHat;
                probes.zTraffic = zFrame;
                probes.soft = soft;
                probes.softCombined = softComb;
                probes.decBits = decBits;
            end

            errTrack = (decBits ~= txBitsStore(:, decodedFrameIdx));
            trackFrameErr(decodedFrameIdx) = nnz(errTrack);
            if decodedFrameIdx > cfg.startupFrames
                trackBitPosErr = trackBitPosErr + errTrack;
            end

            readyCond = (useHwPilot && size(hHatQueue, 1) >= nSyms) || ...
                        (~useHwPilot && size(zTrafficQueue, 1) >= nSyms + D);
        end

        % --- 5. Paired Genie Reference Receiver (Always Float) ---
        if cfg.runGenie && rxFrameIdx <= totalMeasureFrames
            numP = numel(cfg.pathDelaySamples);
            zGenie = complex(zeros(nSyms, numP));
            for p = 1:numP
                tau = cfg.pathDelaySamples(p);
                seg = rxFrame(tau + 1 : osr : tau + nChips*osr);
                despread = reshape(seg .* pnConj, 64, nSyms);
                zGenie(:, p) = ((cfg.trafficWalsh.' * despread).' ) / (64 * trafficAmpEff);
            end
            hTrueEff = (agcGainStore(:, rxFrameIdx) * cfg.txScale) .* genieHStore(:, :, rxFrameIdx);
            softGenie = real(sum(conj(hTrueEff) .* zGenie, 2));
            % Genie always uses float vitdec for clean reference.
            decGenie = decode_genie_float(softGenie, nTotal, nBits, cfg);
            errGenie = (decGenie ~= txBitsStore(:, rxFrameIdx));
            genieFrameErr(rxFrameIdx) = nnz(errGenie);
            if rxFrameIdx > cfg.startupFrames
                genieBitPosErr = genieBitPosErr + errGenie;
            end
        end

        % --- 6. Periodic Background Searcher ---
        if (~cfg.freezeSearcherAfterStartup || rxFrameIdx <= cfg.startupFrames) && ...
                mod(rxFrameIdx - 1, cfg.searchPeriodFrames) == 0
            [searchState, sInfo] = link_fx_searcher_step(rxFrame, pnPhaseRx, searchState, cfg);
            if recRanges && isfield(sInfo, 'cohMaxAbs')
                ranges = update_range(ranges, 'search.cohAcc', sInfo.cohMaxAbs);
                ranges = update_range(ranges, 'search.cohScaled', sInfo.cohScaledMaxAbs);
                ranges = update_range(ranges, 'search.instEnergy', sInfo.instEnergy);
                ranges = update_range(ranges, 'search.avgEnergy', sInfo.avgEnergy);
                if isfield(sInfo, 'floorSum')
                    ranges = update_range(ranges, 'search.floorSum', sInfo.floorSum);
                end
            end
            if recProbes && rxFrameIdx == cfg.startupFrames + 1
                probes.searchInstEnergy = sInfo.instEnergy;
                probes.searchAvgEnergy = sInfo.avgEnergy;
                probes.searchDelays = sInfo.fingerDelays;
                probes.searchActive = sInfo.fingerActive;
            end
            for f = 1:maxF
                if searchState.fingerChanged(f)
                    fingerSegId(f) = fingerSegId(f) + 1;
                    if rxFrameIdx > cfg.startupFrames && rxFrameIdx <= totalMeasureFrames
                        reassignmentCount = reassignmentCount + 1;
                    end
                end
            end
        end

        % Advance explicit time reference state (Req 5a).
        timingState.sysChipCount = timingState.sysChipCount + int64(nChips);
        timingState.pnPhase = mod(timingState.pnPhase + int64(nChips), int64(pnLen));
    end
end

elapsedSec = toc(tStart);
measIdx = (cfg.startupFrames + 1) : totalMeasureFrames;
totalBits = numel(measIdx) * nBits;

trueDelays = sort(cfg.pathDelaySamples(:));
exactMatch = false(numel(measIdx), 1);
within1Match = false(numel(measIdx), 1);
activeCount = sum(fingerActiveTrace(measIdx, :), 2);
for k = 1:numel(measIdx)
    idx = measIdx(k);
    act = fingerActiveTrace(idx, :);
    dAct = sort(fingerDelaysTrace(idx, act).');
    if numel(dAct) == numel(trueDelays)
        exactMatch(k) = all(dAct == trueDelays);
        within1Match(k) = all(abs(dAct - trueDelays) <= 1);
    end
end

simSeconds = totalMeasureFrames * cfg.frameSeconds;
out = struct();
out.cfg = cfg;
out.measuredFrames = numel(measIdx);
out.measuredBits = totalBits;
out.simSeconds = simSeconds;
out.elapsedSeconds = elapsedSec;
out.secPerSimSec = elapsedSec / simSeconds;

out.trackErrors = sum(trackFrameErr(measIdx));
out.trackBer = out.trackErrors / totalBits;
out.trackFer = mean(trackFrameErr(measIdx) > 0);
out.trackFrameErrors = trackFrameErr(measIdx);
out.trackBitPosErrors = trackBitPosErr;

if cfg.runGenie
    out.genieErrors = sum(genieFrameErr(measIdx));
    out.genieBer = out.genieErrors / totalBits;
    out.genieFer = mean(genieFrameErr(measIdx) > 0);
    out.genieFrameErrors = genieFrameErr(measIdx);
    out.genieBitPosErrors = genieBitPosErr;
end
if ~isempty(cfg.powerProfileFn)
    out.powerProfileBlocksDb = powerProfileBlocks(:);
end

out.hInit = hInit;
out.timingState = timingState;
out.fingerDelaysTrace = fingerDelaysTrace;
out.fingerActiveTrace = fingerActiveTrace;
out.fingerExactFrac = mean(exactMatch);
out.fingerWithin1Frac = mean(within1Match);
out.fingerMeanActive = mean(activeCount);
out.reassignmentCount = reassignmentCount;
out.agcGainBlocksDb = agcTraceBlocks(:);
out.agcSteadyStdDb = std(agcTraceBlocks(:, measIdx), 0, 'all');
out.agcFinalGainDb = agcState.gainDb;
if recProbes, out.probes = probes; end
if recRanges, out.ranges = finalize_ranges(ranges); end
if recSoftAll
    out.softAllStore = softAllStore;
    out.txBitsMeasStore = txBitsMeasStore;
end
end

function [walshOut, desMax, pilAccMax, rkAccMax] = finger_despread( ...
    rxFrame, curDelays, curActive, pnConj, pnI, pnQ, walshCodes, walshScales, ...
    idxPilotCh, idxTrafficCh, osr, nChips, nSyms, cfg)
% Multi-Walsh finger despreading supporting arbitrary Walsh list (Req 5c).
maxF = numel(curDelays);
numWalsh = size(walshCodes, 2);
walshOut = complex(zeros(nSyms, maxF, numWalsh));
desMax = 0; pilAccMax = 0; rkAccMax = 0;

useFxP = cfg.fixed.Pilot;
useFxR = cfg.fixed.Rake;
anyFx = useFxP || useFxR;

if anyFx
    fIn  = fixed_fmt(cfg, 'finger.input',    cfg.fx.signal);
    fDes = fixed_fmt(cfg, 'finger.despread', cfg.fx.signal);
    rxFx = fx_node(rxFrame, fIn, 'finger.input');
    invSqrt2 = 1 / sqrt(2);
end

for f = 1:maxF
    if ~curActive(f), continue; end
    tau = curDelays(f);
    segIdx = tau + 1 : osr : tau + nChips*osr;

    % Float despread (needed if either Pilot or Rake is float).
    if ~useFxP || ~useFxR
        seg = rxFrame(segIdx);
        desFloat = reshape(seg .* pnConj, 64, nSyms);
        if cfg.recordRanges && ~anyFx
            desMax = max(desMax, max(max(abs(real(desFloat(:)))), max(abs(imag(desFloat(:))))) * sqrt(2));
        end
    end

    % Fixed unscaled PN sign-combine (zero multipliers).
    if anyFx
        segQ = rxFx.q(segIdx);
        p1 = fx_value(real(segQ) .* pnI, fIn, rxFx.bound);
        p2 = fx_value(imag(segQ) .* pnQ, fIn, rxFx.bound);
        p3 = fx_value(imag(segQ) .* pnI, fIn, rxFx.bound);
        p4 = fx_value(real(segQ) .* pnQ, fIn, rxFx.bound);
        dRe = fx_add(p1, p2, fDes, 'finger.despread.re');
        dIm = fx_sub(p3, p4, fDes, 'finger.despread.im');
        desFx = fx_value(reshape(complex(dRe.q, dIm.q), 64, nSyms), fDes, max(dRe.bound, dIm.bound));
        if cfg.recordRanges
            dD = double(desFx);
            desMax = max(desMax, max(max(abs(real(dD(:)))), max(abs(imag(dD(:))))));
        end
    end

    for ch = 1:numWalsh
        w = walshCodes(:, ch);
        sc = walshScales(ch);
        isPilot = (ch == idxPilotCh);
        isTraffic = (ch == idxTrafficCh);
        useFxCh = (isPilot && useFxP) || (~isPilot && useFxR);

        if useFxCh
            if isPilot
                % Walsh 0 is all +1: direct 64-chip accumulate, >> 6, multiply by 1/(A_p*sqrt(2)).
                aFx = fx_acc(desFx, fixed_fmt(cfg, 'pilot.acc', cfg.fx.acc), 'pilot.acc', 1, 'fast');
                if cfg.recordRanges
                    aD = double(aFx);
                    pilAccMax = max(pilAccMax, max(max(abs(real(aD))), max(abs(imag(aD)))));
                end
                sFx = fx_shift(aFx, -6, fixed_fmt(cfg, 'pilot.shift', cfg.fx.signal), 'pilot.shift');
                cFx = fx_node(invSqrt2 / sc, fixed_fmt(cfg, 'pilot.scaleCoef', cfg.fx.coef), 'pilot.scaleCoef');
                yFx = fx_mul(sFx, cFx, fixed_fmt(cfg, 'pilot.sym', cfg.fx.signal), 'pilot.sym');
                walshOut(:, f, ch) = double(yFx).';
            else
                % General Walsh +/-1 sign flip (exact, zero multiplier), 64-chip acc, >> 6, scale.
                wFx = fx_value(desFx.q .* w, fDes, desFx.bound);
                aFx = fx_acc(wFx, fixed_fmt(cfg, 'rake.acc', cfg.fx.acc), 'rake.acc', 1, 'fast');
                if cfg.recordRanges && isTraffic
                    aD = double(aFx);
                    rkAccMax = max(rkAccMax, max(max(abs(real(aD))), max(abs(imag(aD)))));
                end
                sFx = fx_shift(aFx, -6, fixed_fmt(cfg, 'rake.shift', cfg.fx.signal), 'rake.shift');
                cFx = fx_node(invSqrt2 / sc, fixed_fmt(cfg, 'rake.scaleCoef', cfg.fx.coef), 'rake.scaleCoef');
                zFx = fx_mul(sFx, cFx, fixed_fmt(cfg, 'rake.sym', cfg.fx.signal), 'rake.sym');
                walshOut(:, f, ch) = double(zFx).';
            end
        else
            if isPilot
                sSum = sum(desFloat, 1).';
                if cfg.recordRanges
                    pilAccMax = max(pilAccMax, max(max(abs(real(sSum))), max(abs(imag(sSum)))) * sqrt(2));
                end
                walshOut(:, f, ch) = sSum / (64 * sc);
            else
                sSum = (w.' * desFloat).';
                if cfg.recordRanges && isTraffic
                    rkAccMax = max(rkAccMax, max(max(abs(real(sSum))), max(abs(imag(sSum)))) * sqrt(2));
                end
                walshOut(:, f, ch) = sSum / (64 * sc);
            end
        end
    end
end
end

function [hHat, maBuf, maSegBuf, iirH, iirInit] = legacy_pilot_filter( ...
    yPilotQueue, segIdQueue, actFrame, maBuf, maSegBuf, iirH, iirInit, nSyms, D, cfg)
% Exact copy of a9c75c0 pilot filter for bit-exact regression when hwFriendly=false.
maxF = cfg.maxFingers;
hHat = complex(zeros(nSyms, maxF));
if strcmp(cfg.pilotFilterMode, 'ma_sym')
    histLen = size(maBuf, 1);
    yWin = [maBuf; yPilotQueue(1:nSyms + D, :)];
    sWin = [maSegBuf; segIdQueue(1:nSyms + D, :)];
    for f = 1:maxF
        for n = 1:nSyms
            if ~actFrame(n, f), continue; end
            center = histLen + n;
            lo = max(1, center - D);
            hi = min(size(yWin, 1), center + D);
            sameSeg = (sWin(lo:hi, f) == sWin(center, f));
            hHat(n, f) = mean(yWin(lo - 1 + find(sameSeg), f));
        end
    end
    fullHistY = [maBuf; yPilotQueue(1:nSyms, :)];
    fullHistS = [maSegBuf; segIdQueue(1:nSyms, :)];
    keepStart = max(1, size(fullHistY, 1) - D + 1);
    maBuf = fullHistY(keepStart:end, :);
    maSegBuf = fullHistS(keepStart:end, :);
elseif strcmp(cfg.pilotFilterMode, 'ma')
    L = cfg.pilotFilterLen;
    histLen = size(maBuf, 1);
    yWin = [maBuf; yPilotQueue(1:nSyms, :)];
    sWin = [maSegBuf; segIdQueue(1:nSyms, :)];
    for f = 1:maxF
        for n = 1:nSyms
            if ~actFrame(n, f), continue; end
            center = histLen + n;
            lo = max(1, center - L + 1);
            sameSeg = (sWin(lo:center, f) == sWin(center, f));
            hHat(n, f) = mean(yWin(lo - 1 + find(sameSeg), f));
        end
    end
    fullHistY = [maBuf; yPilotQueue(1:nSyms, :)];
    fullHistS = [maSegBuf; segIdQueue(1:nSyms, :)];
    keepStart = max(1, size(fullHistY, 1) - (L - 1) + 1);
    maBuf = fullHistY(keepStart:end, :);
    maSegBuf = fullHistS(keepStart:end, :);
else
    a = cfg.pilotIirAlpha;
    yF = yPilotQueue(1:nSyms, :);
    sF = segIdQueue(1:nSyms, :);
    for f = 1:maxF
        for n = 1:nSyms
            if ~actFrame(n, f)
                iirInit(f) = false;
                continue
            end
            if ~iirInit(f) || (n > 1 && sF(n, f) ~= sF(n-1, f)) || ...
                    (n == 1 && ~isempty(maSegBuf) && sF(1, f) ~= maSegBuf(end, f))
                iirH(f) = yF(n, f);
                iirInit(f) = true;
            else
                iirH(f) = (1 - a) * iirH(f) + a * yF(n, f);
            end
            hHat(n, f) = iirH(f);
        end
    end
    maSegBuf = sF(end, :);
end
end

function decoded = decode_genie_float(soft, nTotal, nPayload, cfg)
restored = zeros(size(soft));
restored(cfg.trafficPermutation) = soft;
if cfg.rateRepetition > 1
    restored = sum(reshape(restored, cfg.rateRepetition, []), 1).';
end
if cfg.tailBits
    decFull = vitdec(restored, cfg.trellis, nTotal, 'term', 'unquant');
    decoded = decFull(1:nPayload);
else
    decoded = vitdec(restored, cfg.trellis, 40, 'trunc', 'unquant');
end
end

function r = init_range_tracker()
r = struct();
end

function r = update_range(r, nodeName, vals)
if isempty(vals), return; end
fn = strrep(nodeName, '.', '_');
if ~isreal(vals)
    v = [abs(real(vals(:))); abs(imag(vals(:)))];
else
    v = abs(vals(:));
end
if ~isfield(r, fn)
    r.(fn) = struct('name', nodeName, 'maxAbs', 0, 'count', 0, 'samples', zeros(0, 1));
end
st = r.(fn);
st.maxAbs = max(st.maxAbs, max(v));
st.count = st.count + numel(v);
% Keep up to 100,000 subsampled values per node for accurate p50/p95/p99/p99.9 percentiles.
cap = 100000;
if numel(st.samples) < cap
    need = cap - numel(st.samples);
    if numel(v) <= need
        st.samples = [st.samples; v];
    else
        step = max(1, floor(numel(v) / need));
        take = v(1:step:end);
        st.samples = [st.samples; take(1:min(need, numel(take)))];
    end
end
r.(fn) = st;
end

function out = finalize_ranges(r)
fns = fieldnames(r);
out = struct();
for k = 1:numel(fns)
    st = r.(fns{k});
    s = st.samples;
    if isempty(s)
        pct = [0 0 0 0];
    else
        pct = prctile(s, [50, 95, 99, 99.9]);
    end
    out.(fns{k}) = struct('name', st.name, 'maxAbs', st.maxAbs, 'count', st.count, ...
        'p50', pct(1), 'p95', pct(2), 'p99', pct(3), 'p999', pct(4));
end
end
