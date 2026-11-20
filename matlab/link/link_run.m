function out = link_run(cfg)
% Run a continuous streaming floating-point CDMA link simulation.
% Processes 20 ms frames sequentially with all Tx, channel, AGC, FIR, Searcher,
% pilot filter, and buffer states carried across frame boundaries.
tStart = tic;
osr = cfg.samplesPerChip;
nChips = cfg.chipsPerFrame;          % 24576
nSyms = cfg.symbolsPerFrame;         % 384
nSamp = cfg.samplesPerFrame;         % 98304
nBits = cfg.payloadPerFrame;         % 192
maxDelay = cfg.searchMaxDelaySamples;
groupDelay = cfg.matchFilterGroupDelay;
pnLen = numel(cfg.shortPn);          % 32768
syncLen = numel(cfg.syncWave);       % 98304
taps = cfg.matchFilterTaps(:);

% Pilot filter buffering latency D (in symbols): D > 0 only for symmetric MA.
if strcmp(cfg.pilotFilterMode, 'ma_sym')
    D = (cfg.pilotFilterLen - 1) / 2;
else
    D = 0;
end
extraRxFrames = ceil((D + 1) / nSyms); % extra frame(s) so last measured frame flushes D symbols
totalMeasureFrames = cfg.startupFrames + cfg.measureFrames;
totalTxFrames = totalMeasureFrames + extraRxFrames + 1; % +1 for FIR groupDelay + maxDelay alignment

% Noise variance per 4x complex sample: Eb = (traffic energy per frame) / N_payload
% = (trafficAmpEff * txScale)^2 * (chipsPerFrame / payloadPerFrame).
ebChipFactor = cfg.chipRate / (nBits / cfg.frameSeconds); % chips per payload bit (24576 / N_payload)
trafficAmpEff = cfg.trafficAmplitudeEff;
noiseVar = (trafficAmpEff * cfg.txScale)^2 * ebChipFactor / 10^(cfg.EbNoDb / 10);

% Independent RNG streams carried continuously across frames.
bitStream = RandStream('mt19937ar', 'Seed', cfg.seed);
noiseStream = RandStream('mt19937ar', 'Seed', cfg.seed + 100000);

% Carried Tx & Channel states
txFirState = zeros(numel(taps) - 1, 1);
txDelayBuf = complex(zeros(maxDelay, 1));
fadingState = link_fading_init(cfg);
hInit = fadingState.lastGridH(:).';
agcState = struct('gainDb', 0);
mfFirState = zeros(numel(taps) - 1, 1);
mfQueue = complex(zeros(0, 1));
groupDelayTrimmed = false;

% Carried Receiver states
searchState = struct('sweepCount', 0, 'avgEnergy', [], ...
    'fingerDelays', zeros(cfg.maxFingers, 1), ...
    'fingerActive', false(cfg.maxFingers, 1), ...
    'fingerChanged', false(cfg.maxFingers, 1));

% Per-finger pilot filter states
maxF = cfg.maxFingers;
iirH = complex(zeros(1, maxF));
iirInit = false(1, maxF);
maBuf = complex(zeros(0, maxF));
maSegBuf = zeros(0, maxF);
fingerSegId = zeros(1, maxF);

% Symbol-level queues for symmetric MA latency D (also used uniformly when D = 0)
yPilotQueue = complex(zeros(0, maxF));
zTrafficQueue = complex(zeros(0, maxF));
segIdQueue = zeros(0, maxF);
activeQueue = false(0, maxF);

% Queues of transmitted bits and genie channel gains aligned to Rx frame index
txBitsStore = zeros(nBits, totalTxFrames);
genieHStore = complex(zeros(nSyms, numel(cfg.pathDelays), totalTxFrames));
agcGainStore = zeros(nSyms, totalTxFrames);
agcTraceBlocks = zeros(nSamp / cfg.agcBlockSamples, totalTxFrames);

% Frozen-h ablation state
frozenCaptured = false;
frozenDelays = zeros(maxF, 1);
frozenActive = false(maxF, 1);
frozenH = complex(zeros(maxF, 1));
frozenPilotAccum = complex(zeros(maxF, 1));
frozenPilotCount = 0;

% Metrics storage (for measured frames 1..totalMeasureFrames)
trackFrameErr = zeros(totalMeasureFrames, 1);
genieFrameErr = zeros(totalMeasureFrames, 1);
frozenFrameErr = zeros(totalMeasureFrames, 1);
normMrcFrameErr = zeros(totalMeasureFrames, 1);
trackBitPosErr = zeros(nBits, 1);
genieBitPosErr = zeros(nBits, 1);
powerProfileBlocks = zeros(nSamp / cfg.agcBlockSamples, totalTxFrames);
fingerDelaysTrace = zeros(totalMeasureFrames, maxF);
fingerActiveTrace = false(totalMeasureFrames, maxF);
reassignmentCount = 0;
rxFrameIdx = 0;
decodedFrameIdx = 0;

for txIdx = 1:totalTxFrames
    % --- 1. Continuous Transmitter (pilot + sync + traffic every chip) ---
    bits = double(rand(bitStream, nBits, 1) >= 0.5);
    txBitsStore(:, txIdx) = bits;

    if cfg.tailBits
        encInput = [bits; zeros(cfg.tailBitCount, 1)];
    else
        encInput = bits;
    end
    enc = convenc(encInput, cfg.trellis);             % (384/R)x1 (0-state start; 0-state end if tailBits)
    if cfg.rateRepetition > 1
        enc = repelem(enc, cfg.rateRepetition);       % repeat each code symbol R times -> 384x1
    end
    interleaved = enc(cfg.trafficPermutation);        % 384x1
    trafficChips = kron(1 - 2*interleaved, cfg.trafficWalsh); % 24576x1

    chipStartTx = (txIdx - 1) * nChips;
    syncIdx = mod(chipStartTx + (0:nChips-1).', syncLen) + 1;
    pnIdx = mod(chipStartTx + (0:nChips-1).', pnLen) + 1;
    composite = cfg.pilotAmplitude + cfg.syncWave(syncIdx) + trafficAmpEff * trafficChips;
    txChips = cfg.txScale * composite .* cfg.shortPn(pnIdx);

    stuffed = complex(zeros(nSamp, 1));
    stuffed(1:osr:nSamp) = txChips;
    [txWave, txFirState] = filter(taps, 1, stuffed, txFirState);

    % --- 2. Continuous Multipath Time-Varying Channel + AWGN ---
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

    % Optional large-scale received-power profile (scales signal and noise together, Eb/N0 unchanged)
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

    % --- 3. Continuous AGC + Rx Matched Filter ---
    agcFrozen = cfg.freezeAgcAfterStartup && (txIdx > cfg.startupFrames);
    [adcWave, gainSym, blockGainsDb, agcState] = link_agc_step(chanWave, agcState, cfg, agcFrozen);
    agcGainStore(:, txIdx) = gainSym .* pwrScaleSym;
    agcTraceBlocks(:, txIdx) = blockGainsDb;

    [mfRaw, mfFirState] = filter(taps, 1, adcWave, mfFirState);
    mfQueue = [mfQueue; mfRaw]; %#ok<AGROW>
    if ~groupDelayTrimmed
        mfQueue = mfQueue(groupDelay + 1 : end);
        groupDelayTrimmed = true;
    end

    % --- 4. Process aligned Rx frame(s) whenever enough samples are queued ---
    while numel(mfQueue) >= nSamp + maxDelay && rxFrameIdx < totalMeasureFrames + extraRxFrames
        rxFrameIdx = rxFrameIdx + 1;
        rxFrame = mfQueue(1 : nSamp + maxDelay);
        mfQueue = mfQueue(nSamp + 1 : end);

        chipStartRx = (rxFrameIdx - 1) * nChips;
        pnRxIdx = mod(chipStartRx + (0:nChips-1).', pnLen) + 1;
        pnConj = conj(cfg.shortPn(pnRxIdx));

        % Record currently active fingers used for this frame's demodulation
        curDelays = searchState.fingerDelays;
        curActive = searchState.fingerActive;
        if rxFrameIdx <= totalMeasureFrames
            fingerDelaysTrace(rxFrameIdx, :) = curDelays.';
            fingerActiveTrace(rxFrameIdx, :) = curActive.';
        end

        % Despread pilot (Walsh 0) and traffic (Walsh 1) per active finger
        yPilot = complex(zeros(nSyms, maxF));
        zTraffic = complex(zeros(nSyms, maxF));
        for f = 1:maxF
            if ~curActive(f), continue; end
            tau = curDelays(f);
            seg = rxFrame(tau + 1 : osr : tau + nChips*osr);
            despread = reshape(seg .* pnConj, 64, nSyms);
            yPilot(:, f) = (sum(despread, 1).' ) / (64 * cfg.pilotAmplitude);
            zTraffic(:, f) = ((cfg.trafficWalsh.' * despread).' ) / (64 * trafficAmpEff);
        end

        % Frozen-h ablation: accumulate pilot during last startup frame, then freeze
        if cfg.runFrozenH && ~frozenCaptured && rxFrameIdx == cfg.startupFrames
            frozenDelays = curDelays;
            frozenActive = curActive;
            for f = 1:maxF
                if frozenActive(f)
                    frozenH(f) = mean(yPilot(:, f));
                end
            end
            frozenCaptured = true;
        end

        % Push into pilot/traffic queues and decode aligned frame(s)
        segMat = repmat(fingerSegId, nSyms, 1);
        actMat = repmat(curActive.', nSyms, 1);
        yPilotQueue = [yPilotQueue; yPilot]; %#ok<AGROW>
        zTrafficQueue = [zTrafficQueue; zTraffic]; %#ok<AGROW>
        segIdQueue = [segIdQueue; segMat]; %#ok<AGROW>
        activeQueue = [activeQueue; actMat]; %#ok<AGROW>

        % Wait until D future symbols are available for symmetric MA (D=0 for causal modes)
        while size(zTrafficQueue, 1) >= nSyms + D && decodedFrameIdx < totalMeasureFrames
            decodedFrameIdx = decodedFrameIdx + 1;
            zFrame = zTrafficQueue(1:nSyms, :);
            actFrame = activeQueue(1:nSyms, :);
            hHat = complex(zeros(nSyms, maxF));

            if strcmp(cfg.pilotFilterMode, 'ma_sym')
                % Need D history symbols before frame + nSyms + D after frame.
                % Prepend history from maBuf (length up to D).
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
                % Save last D symbols up to end of this frame as history for next frame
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
            else % causal one-pole IIR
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

            % Consume this frame from symbol queues
            yPilotQueue = yPilotQueue(nSyms + 1 : end, :);
            zTrafficQueue = zTrafficQueue(nSyms + 1 : end, :);
            segIdQueue = segIdQueue(nSyms + 1 : end, :);
            activeQueue = activeQueue(nSyms + 1 : end, :);

            % Unnormalized MRC: soft = Re(sum_k conj(hHat_k) * z_k)
            soft = real(sum(conj(hHat) .* zFrame .* actFrame, 2));
            if any(actFrame(:))
                decBits = decode_frame(soft, cfg);
            else
                decBits = zeros(nBits, 1);
            end
            errTrack = (decBits ~= txBitsStore(:, decodedFrameIdx));
            trackFrameErr(decodedFrameIdx) = nnz(errTrack);
            if decodedFrameIdx > cfg.startupFrames
                trackBitPosErr = trackBitPosErr + errTrack;
            end

            % Optional paired ablation: tracking hHat WITH per-symbol 1/sum(|hHat|^2) normalization
            if cfg.runNormMrc
                if any(actFrame(:))
                    denom = sum((abs(hHat).^2) .* actFrame, 2);
                    softNorm = zeros(nSyms, 1);
                    valid = denom > eps;
                    softNorm(valid) = soft(valid) ./ denom(valid);
                    decNorm = decode_frame(softNorm, cfg);
                else
                    decNorm = zeros(nBits, 1);
                end
                normMrcFrameErr(decodedFrameIdx) = nnz(decNorm ~= txBitsStore(:, decodedFrameIdx));
            end
        end

        % --- 5. Paired Genie Reference Receiver (same rxFrame) ---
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
            decGenie = decode_frame(softGenie, cfg);
            errGenie = (decGenie ~= txBitsStore(:, rxFrameIdx));
            genieFrameErr(rxFrameIdx) = nnz(errGenie);
            if rxFrameIdx > cfg.startupFrames
                genieBitPosErr = genieBitPosErr + errGenie;
            end
        end

        % --- 6. Paired Frozen-h / Normalized MRC Ablation (same rxFrame) ---
        if cfg.runFrozenH && rxFrameIdx <= totalMeasureFrames
            if frozenCaptured && any(frozenActive)
                zFroz = complex(zeros(nSyms, maxF));
                for f = 1:maxF
                    if ~frozenActive(f), continue; end
                    tau = frozenDelays(f);
                    seg = rxFrame(tau + 1 : osr : tau + nChips*osr);
                    despread = reshape(seg .* pnConj, 64, nSyms);
                    zFroz(:, f) = ((cfg.trafficWalsh.' * despread).' ) / (64 * trafficAmpEff);
                end
                hF = frozenH .* frozenActive;
                denom = sum(abs(hF).^2);
                if denom > eps
                    softFroz = real((zFroz * conj(hF)) / denom);
                    decFroz = decode_frame(softFroz, cfg);
                else
                    decFroz = zeros(nBits, 1);
                end
                frozenFrameErr(rxFrameIdx) = nnz(decFroz ~= txBitsStore(:, rxFrameIdx));
            else
                frozenFrameErr(rxFrameIdx) = nnz(zeros(nBits, 1) ~= txBitsStore(:, rxFrameIdx));
            end
        end

        % --- 7. Periodic Background Searcher (takes effect at next frame/symbol boundary) ---
        if (~cfg.freezeSearcherAfterStartup || rxFrameIdx <= cfg.startupFrames) && ...
                mod(rxFrameIdx - 1, cfg.searchPeriodFrames) == 0
            [searchState, ~] = link_searcher_step(rxFrame, chipStartRx, searchState, cfg);
            for f = 1:maxF
                if searchState.fingerChanged(f)
                    fingerSegId(f) = fingerSegId(f) + 1;
                    if rxFrameIdx > cfg.startupFrames && rxFrameIdx <= totalMeasureFrames
                        reassignmentCount = reassignmentCount + 1;
                    end
                end
            end
        end
    end
end

elapsedSec = toc(tStart);
measIdx = (cfg.startupFrames + 1) : totalMeasureFrames;
totalBits = numel(measIdx) * nBits;

% Compute finger assignment accuracy over measured frames (within +/-1 sample of true delays)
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
if cfg.runFrozenH
    out.frozenErrors = sum(frozenFrameErr(measIdx));
    out.frozenBer = out.frozenErrors / totalBits;
    out.frozenFer = mean(frozenFrameErr(measIdx) > 0);
    out.frozenFrameErrors = frozenFrameErr(measIdx);
end
if cfg.runNormMrc
    out.normMrcErrors = sum(normMrcFrameErr(measIdx));
    out.normMrcBer = out.normMrcErrors / totalBits;
    out.normMrcFer = mean(normMrcFrameErr(measIdx) > 0);
    out.normMrcFrameErrors = normMrcFrameErr(measIdx);
end
if ~isempty(cfg.powerProfileFn)
    out.powerProfileBlocksDb = powerProfileBlocks(:);
end

out.hInit = hInit;
out.fingerDelaysTrace = fingerDelaysTrace;
out.fingerActiveTrace = fingerActiveTrace;
out.fingerExactFrac = mean(exactMatch);
out.fingerWithin1Frac = mean(within1Match);
out.fingerMeanActive = mean(activeCount);
out.reassignmentCount = reassignmentCount;
out.agcGainBlocksDb = agcTraceBlocks(:);
out.agcSteadyStdDb = std(agcTraceBlocks(:, measIdx), 0, 'all');
out.agcFinalGainDb = agcState.gainDb;
end

function decoded = decode_frame(soft, cfg)
restored = zeros(size(soft));
restored(cfg.trafficPermutation) = soft;
if cfg.rateRepetition > 1
    restored = sum(reshape(restored, cfg.rateRepetition, []), 1).';
end
if cfg.tailBits
    % Full-frame terminated Viterbi traceback from state 0; strip trailing zero tail bits
    nTotal = cfg.payloadPerFrame + cfg.tailBitCount;
    decFull = vitdec(restored, cfg.trellis, nTotal, 'term', 'unquant');
    decoded = decFull(1:cfg.payloadPerFrame);
else
    decoded = vitdec(restored, cfg.trellis, 40, 'trunc', 'unquant');
end
end
