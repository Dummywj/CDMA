function results = n1_verify_gains()
%N1_VERIFY_GAINS Numerically verify analytical quantization-noise propagation
% gains from every linear-path receiver node to rake.soft via float noise injection.
% Runs on AWGN 9600 (2.50 dB) and QS [2,7] 9600 (15.0 dB, weak & strong calls),
% plus 4800/2400 bps for rake.repAcc.

rootDir = fileparts(fileparts(fileparts(mfilename('fullpath'))));
addpath(fullfile(rootDir, 'matlab', 'link_fx'));
addpath(fullfile(rootDir, 'matlab', 'link'));
addpath(fullfile(rootDir, 'matlab', 'syncrake'));
addpath(fullfile(rootDir, 'matlab', 'fixed'));

outDir = fullfile(rootDir, 'results', 'link-noise');
if ~exist(outDir, 'dir'), mkdir(outDir); end

% Scenarios to verify:
% 1) AWGN 9600 @ 2.50 dB (G = 1, P = 1, R = 1)
% 2) QS [2,7] 9600 @ 15.0 dB, weak call (gamma_eff ~ 1.0 dB, G = 0.04, P = 2, R = 1)
% 3) QS [2,7] 9600 @ 15.0 dB, medium call (gamma_eff ~ 12 dB, G = 0.50, P = 2, R = 1)
% 4) AWGN 4800 @ 2.50 dB (G = 1, P = 1, R = 2)
scenarios = {
    struct('name', 'AWGN_9600',   'mode', 'awgn',         'EbNoDb', 2.50, 'rate', 9600, ...
           'staticH', [], 'nFrames', 12)
    struct('name', 'QS_weak',     'mode', 'quasi_static', 'EbNoDb', 15.0, 'rate', 9600, ...
           'staticH', [sqrt(0.028)*exp(1j*0.4); sqrt(0.012)*exp(-1j*1.1)], 'nFrames', 12)
    struct('name', 'QS_med',      'mode', 'quasi_static', 'EbNoDb', 15.0, 'rate', 9600, ...
           'staticH', [sqrt(0.35)*exp(1j*0.7); sqrt(0.15)*exp(-1j*0.5)], 'nFrames', 12)
    struct('name', 'AWGN_4800',   'mode', 'awgn',         'EbNoDb', 2.50, 'rate', 4800, ...
           'staticH', [], 'nFrames', 12)
};

nodeList = { ...
    'adc.out', 'mf.product', 'mf.acc', 'mf.out', ...
    'finger.despread', 'rake.acc', 'rake.shift', 'rake.sym', ...
    'pilot.acc', 'pilot.shift', 'pilot.sym', 'pilot.hHat', ...
    'rake.weighted', 'rake.mrc', 'rake.repAcc', 'rake.soft' ...
};

fprintf('=== N1 Noise-Injection Gain Verification ===\n');
results = struct();
rows = {};

for s = 1:numel(scenarios)
    sc = scenarios{s};
    ov = struct('channelMode', sc.mode, 'EbNoDb', sc.EbNoDb, 'trafficRate', sc.rate, ...
        'startupFrames', 5, 'measureFrames', sc.nFrames, 'allFixed', false, ...
        'hwFriendly', true, 'runGenie', false, 'seed', 20269000 + s);
    if ~isempty(sc.staticH)
        ov.staticH = sc.staticH;
        ov.pathDelays = [2; 7];
        ov.pathPowers = [1; 0.36];
    end
    cfg = link_fx_config(ov);

    % Run clean float pass and capture steady-state signals & AGC gain.
    [softClean, infoClean] = run_float_inject(cfg, '', 0);

    % Compute analytical parameters from actual steady-state g_agc & h.
    gAgc2 = infoClean.meanAgcGain2;
    if isempty(sc.staticH)
        hVec = 1.0;
    else
        hVec = sc.staticH(:);
    end
    G = sum(abs(hVec).^2);
    P = numel(hVec);
    R = cfg.rateRepetition;
    Stx = cfg.txScale;
    Ap = cfg.pilotAmplitude;
    AtEff = cfg.trafficAmplitudeEff;
    cRk = 1 / (sqrt(2) * AtEff);
    cPil = 1 / (sqrt(2) * Ap);
    alphaMa = 127 / 128;
    H2 = gAgc2 * (Stx^2) * G;
    ebChipFactor = cfg.chipRate / (cfg.payloadPerFrame / cfg.frameSeconds);
    noiseVarCh = (AtEff * Stx)^2 * ebChipFactor / 10^(sc.EbNoDb / 10);
    sigZth2 = gAgc2 * noiseVarCh / (128 * AtEff^2);
    % Note: pilot.hHat in float has tiny thermal noise; total z variance per I/Q
    % also includes residual signal variance |h_eff|^2, so E[|z_p|^2] = |h_eff,p|^2 + 2*sigZth2.
    % For white pilot error eta_p (var sigma^2 per I/Q), Var(Re(eta_p^* z_p)) = (|h_eff,p|^2 + 2*sigZth2)*sigma^2.
    % Wait: in AWGN/QS, E[|z_p|^2] = |h_eff,p|^2 + 2*sigZth2 (per complex z_p).
    % Re(eta_p^* z_p) = eta_r z_r + eta_i z_i => Var = sigma^2 * (E[z_r^2] + E[z_i^2]) = sigma^2 * (|h_eff,p|^2 + 2*sigZth2).

    fprintf('\n--- Scenario: %s (G=%.4f, P=%d, R=%d, g_agc=%.4f, H2=%.5f, sigZth2=%.5f) ---\n', ...
        sc.name, G, P, R, sqrt(gAgc2), H2, sigZth2);
    fprintf('%-16s | %12s | %12s | %8s | %8s\n', 'Node', 'Theory K_i', 'Meas K_i', 'Ratio', 'Err(dB)');
    fprintf('%s\n', repmat('-', 1, 68));

    % Also check MF tap-sum and chip autocorrelation factor
    hTap = cfg.matchFilterTaps(:);
    sumH2 = sum(hTap.^2);

    sigmaInj = 1e-4; % small enough for linear regime, >> machine eps
    for ni = 1:numel(nodeList)
        nd = nodeList{ni};
        if strcmp(nd, 'rake.repAcc') && R == 1
            continue;
        end
        [softPert, ~] = run_float_inject(cfg, nd, sigmaInj);
        diffSoft = softPert - softClean;
        measK = var(diffSoft(:), 1) / (sigmaInj^2);

        % Analytical gain formula K_i(G, R)
        switch nd
            case {'adc.out', 'mf.input', 'mf.out', 'finger.input'}
                % Traffic path + tiny pilot path contribution
                kTraf = R * (alphaMa^2) * H2 * (cRk^2 / 32) * sumH2;
                kPil  = R * (127 / 128^2) * (cPil^2 / 32) * (H2 + 2 * P * sigZth2) * sumH2;
                thK = kTraf + kPil;
            case {'mf.product', 'mf.acc'}
                kTraf = 48 * R * (alphaMa^2) * H2 * (cRk^2 / 32);
                kPil  = 48 * R * (127 / 128^2) * (cPil^2 / 32) * (H2 + 2 * P * sigZth2);
                thK = kTraf + kPil;
            case 'finger.despread'
                kTraf = R * (alphaMa^2) * H2 * (cRk^2 / 64);
                kPil  = R * (127 / 128^2) * (cPil^2 / 64) * (H2 + 2 * P * sigZth2);
                thK = kTraf + kPil;
            case 'rake.acc'
                thK = R * (alphaMa^2) * H2 * (cRk^2 / 64);
            case 'rake.shift'
                thK = R * (alphaMa^2) * H2 * (cRk^2);
            case 'rake.sym'
                thK = R * (alphaMa^2) * H2;
            case 'pilot.acc'
                thK = R * (127 / 128^2) * (cPil^2 / 64) * (H2 + 2 * P * sigZth2);
            case 'pilot.shift'
                thK = R * (127 / 128^2) * (cPil^2) * (H2 + 2 * P * sigZth2);
            case 'pilot.sym'
                thK = R * (127 / 128^2) * (H2 + 2 * P * sigZth2);
            case 'pilot.hHat'
                thK = R * (H2 + 2 * P * sigZth2);
            case 'rake.weighted'
                thK = R * P;
            case 'rake.mrc'
                thK = R * P;
            case 'rake.repAcc'
                thK = R;
            case 'rake.soft'
                thK = R;
        end
        ratio = measK / thK;
        errDb = 10 * log10(ratio);
        fprintf('%-16s | %12.5e | %12.5e | %8.4f | %+7.3f\n', nd, thK, measK, ratio, errDb);
        rows(end+1, :) = {sc.name, nd, thK, measK, ratio, errDb}; %#ok<AGROW>
    end
end

T = cell2table(rows, 'VariableNames', {'scenario', 'node', 'theory_K', 'meas_K', 'ratio', 'err_db'});
writetable(T, fullfile(outDir, 'n1_gain_verify.csv'));
results.table = T;
fprintf('\nSaved %s\n', fullfile(outDir, 'n1_gain_verify.csv'));
end

function [softAll, info] = run_float_inject(cfg, injectNode, sigma)
% Standalone float pass matching link_fx_run (hwFriendly=true) with optional
% white Gaussian noise injection (std=sigma per real/imag component) at injectNode.
osr = cfg.samplesPerChip;
nChips = cfg.chipsPerFrame;
nSyms = cfg.symbolsPerFrame;
nSamp = cfg.samplesPerFrame;
nBits = cfg.payloadPerFrame;
nTotal = nBits + cfg.tailBitCount;
maxDelay = cfg.searchWindowStartSamples + cfg.searchWindowLengthSamples - 1;
groupDelay = cfg.matchFilterGroupDelay;
pnLen = numel(cfg.shortPn);
syncLen = numel(cfg.syncWave);
taps = cfg.matchFilterTaps(:);
D = (cfg.pilotFilterLen - 1) / 2;
extraRxFrames = ceil((D + 1) / nSyms);
totalMeasureFrames = cfg.startupFrames + cfg.measureFrames;
totalTxFrames = totalMeasureFrames + extraRxFrames + 1;

ebChipFactor = cfg.chipRate / (nBits / cfg.frameSeconds);
trafficAmpEff = cfg.trafficAmplitudeEff;
noiseVar = (trafficAmpEff * cfg.txScale)^2 * ebChipFactor / 10^(cfg.EbNoDb / 10);

bitStream = RandStream('mt19937ar', 'Seed', cfg.seed);
noiseStream = RandStream('mt19937ar', 'Seed', cfg.seed + 100000);
injStream = RandStream('mt19937ar', 'Seed', cfg.seed + 777777);

txFirState = zeros(numel(taps) - 1, 1);
txDelayBuf = complex(zeros(maxDelay, 1));
fadingState = link_fading_init(cfg);
agcState = struct('gainDb', 0, 'gainIdx', 0);
mfFirState = zeros(numel(taps) - 1, 1);
mfQueue = complex(zeros(0, 1));
groupDelayTrimmed = false;

maxF = cfg.maxFingers;
trueDelays = cfg.pathDelaySamples(:);
% Lock fingers to true delays to isolate pure linear-path gain (no searcher jitter).
curDelays = zeros(maxF, 1);
curActive = false(maxF, 1);
curDelays(1:numel(trueDelays)) = trueDelays;
curActive(1:numel(trueDelays)) = true;

maState = [];
hHatQueue = complex(zeros(0, maxF));
zTrafficQueue = complex(zeros(0, maxF));
activeQueue = false(0, maxF);
rxFrameIdx = 0;
decodedFrameIdx = 0;

softAll = zeros(2 * nTotal, cfg.measureFrames);
agcGains2 = [];
invSqrt2 = 1 / sqrt(2);
cPil = invSqrt2 / cfg.pilotAmplitude;
cRk  = invSqrt2 / trafficAmpEff;

for txIdx = 1:totalTxFrames
    bits = double(rand(bitStream, nBits, 1) >= 0.5);
    encInput = [bits; zeros(cfg.tailBitCount, 1)];
    enc = convenc(encInput, cfg.trellis);
    if cfg.rateRepetition > 1
        enc = repelem(enc, cfg.rateRepetition);
    end
    interleaved = enc(cfg.trafficPermutation);
    trafficChips = kron(1 - 2*interleaved, cfg.trafficWalsh);
    chipStartTx = (txIdx - 1) * nChips;
    syncIdx = mod(chipStartTx + (0:nChips-1).', syncLen) + 1;
    pnIdx = mod(chipStartTx + (0:nChips-1).', pnLen) + 1;
    composite = cfg.pilotAmplitude + cfg.syncWave(syncIdx) + trafficAmpEff * trafficChips;
    txChips = cfg.txScale * composite .* cfg.shortPn(pnIdx);
    stuffed = complex(zeros(nSamp, 1));
    stuffed(1:osr:nSamp) = txChips;
    [txWave, txFirState] = filter(taps, 1, stuffed, txFirState);

    [hSamp, ~, fadingState] = link_fading_step(fadingState, nSamp, 64 * osr);
    txExt = [txDelayBuf; txWave];
    chanWave = complex(zeros(nSamp, 1));
    for p = 1:numel(cfg.pathDelaySamples)
        tau = cfg.pathDelaySamples(p);
        chanWave = chanWave + hSamp(:, p) .* txExt(maxDelay - tau + (1:nSamp));
    end
    txDelayBuf = txWave(end - maxDelay + 1 : end);
    noise = sqrt(noiseVar / 2) * complex(randn(noiseStream, nSamp, 1), randn(noiseStream, nSamp, 1));
    chanWave = chanWave + noise;

    % Freeze AGC after startup so clean and perturbed runs have identical g_agc!
    agcFrozen = (txIdx > cfg.startupFrames);
    [adcWave, gainSym, ~, agcState] = link_fx_agc_step(chanWave, agcState, cfg, agcFrozen);
    if txIdx > cfg.startupFrames && txIdx <= totalMeasureFrames
        agcGains2 = [agcGains2; gainSym.^2]; %#ok<AGROW>
    end

    if strcmp(injectNode, 'adc.out')
        adcWave = adcWave + sigma * complex(randn(injStream, nSamp, 1), randn(injStream, nSamp, 1));
    end

    [mfRaw, mfFirState] = filter(taps, 1, adcWave, mfFirState);
    if strcmp(injectNode, 'mf.product') || strcmp(injectNode, 'mf.acc')
        % 48 independent tap roundings per output sample -> variance 48 * sigma^2 per I/Q
        mfRaw = mfRaw + sqrt(48) * sigma * complex(randn(injStream, nSamp, 1), randn(injStream, nSamp, 1));
    end
    if strcmp(injectNode, 'mf.out')
        mfRaw = mfRaw + sigma * complex(randn(injStream, nSamp, 1), randn(injStream, nSamp, 1));
    end

    mfQueue = [mfQueue; mfRaw]; %#ok<AGROW>
    if ~groupDelayTrimmed
        mfQueue = mfQueue(groupDelay + 1 : end);
        groupDelayTrimmed = true;
    end

    while numel(mfQueue) >= nSamp + maxDelay && rxFrameIdx < totalMeasureFrames + extraRxFrames
        rxFrameIdx = rxFrameIdx + 1;
        rxFrame = mfQueue(1 : nSamp + maxDelay);
        mfQueue = mfQueue(nSamp + 1 : end);

        pnPhaseRx = mod((rxFrameIdx - 1) * nChips, pnLen);
        pnRxIdx = mod(pnPhaseRx + (0:nChips-1).', pnLen) + 1;
        pnI = cfg.shortPnI(pnRxIdx);
        pnQ = cfg.shortPnQ(pnRxIdx);

        yPilot = complex(zeros(nSyms, maxF));
        zTraffic = complex(zeros(nSyms, maxF));
        for f = 1:maxF
            if ~curActive(f), continue; end
            tau = curDelays(f);
            seg = rxFrame(tau + 1 : osr : tau + nChips*osr);
            desRe = real(seg) .* pnI + imag(seg) .* pnQ;
            desIm = imag(seg) .* pnI - real(seg) .* pnQ;
            des = reshape(complex(desRe, desIm), 64, nSyms);
            if strcmp(injectNode, 'finger.despread')
                des = des + sigma * complex(randn(injStream, 64, nSyms), randn(injStream, 64, nSyms));
            end

            % Pilot path
            pAcc = sum(des, 1).';
            if strcmp(injectNode, 'pilot.acc')
                pAcc = pAcc + sqrt(64) * sigma * complex(randn(injStream, nSyms, 1), randn(injStream, nSyms, 1));
            end
            pSh = pAcc / 64;
            if strcmp(injectNode, 'pilot.shift')
                pSh = pSh + sigma * complex(randn(injStream, nSyms, 1), randn(injStream, nSyms, 1));
            end
            pSym = pSh * cPil;
            if strcmp(injectNode, 'pilot.sym')
                pSym = pSym + sigma * complex(randn(injStream, nSyms, 1), randn(injStream, nSyms, 1));
            end
            yPilot(:, f) = pSym;

            % Traffic path
            rAcc = (cfg.trafficWalsh.' * des).';
            if strcmp(injectNode, 'rake.acc')
                rAcc = rAcc + sqrt(64) * sigma * complex(randn(injStream, nSyms, 1), randn(injStream, nSyms, 1));
            end
            rSh = rAcc / 64;
            if strcmp(injectNode, 'rake.shift')
                rSh = rSh + sigma * complex(randn(injStream, nSyms, 1), randn(injStream, nSyms, 1));
            end
            rSym = rSh * cRk;
            if strcmp(injectNode, 'rake.sym')
                rSym = rSym + sigma * complex(randn(injStream, nSyms, 1), randn(injStream, nSyms, 1));
            end
            zTraffic(:, f) = rSym;
        end

        segMat = zeros(nSyms, maxF);
        actMat = repmat(curActive.', nSyms, 1);
        zTrafficQueue = [zTrafficQueue; zTraffic]; %#ok<AGROW>
        activeQueue = [activeQueue; actMat]; %#ok<AGROW>
        [hHatNew, maState] = link_fx_pilot_ma(yPilot, segMat, actMat, maState, cfg);
        hHatQueue = [hHatQueue; hHatNew]; %#ok<AGROW>

        while size(hHatQueue, 1) >= nSyms && decodedFrameIdx < totalMeasureFrames
            decodedFrameIdx = decodedFrameIdx + 1;
            zFrame = zTrafficQueue(1:nSyms, :);
            actFrame = activeQueue(1:nSyms, :);
            hHat = hHatQueue(1:nSyms, :);
            hHatQueue = hHatQueue(nSyms + 1 : end, :);
            zTrafficQueue = zTrafficQueue(nSyms + 1 : end, :);
            activeQueue = activeQueue(nSyms + 1 : end, :);

            if strcmp(injectNode, 'pilot.hHat')
                hHat = hHat + actFrame .* (sigma * complex(randn(injStream, nSyms, maxF), randn(injStream, nSyms, maxF)));
            end

            wRe = real(conj(hHat) .* zFrame) .* actFrame;
            if strcmp(injectNode, 'rake.weighted')
                wRe = wRe + actFrame .* (sigma * randn(injStream, nSyms, maxF));
            end
            soft = sum(wRe, 2);
            if strcmp(injectNode, 'rake.mrc')
                nAct = sum(actFrame, 2);
                soft = soft + sqrt(nAct) .* (sigma * randn(injStream, nSyms, 1));
            end
            if strcmp(injectNode, 'rake.soft')
                soft = soft + sigma * randn(injStream, nSyms, 1);
            end

            restored = zeros(size(soft));
            restored(cfg.trafficPermutation) = soft;
            R = cfg.rateRepetition;
            if R > 1
                mat = reshape(restored, R, []);
                softComb = sum(mat, 1).';
                if strcmp(injectNode, 'rake.repAcc')
                    softComb = softComb + sqrt(R) * sigma * randn(injStream, numel(softComb), 1);
                end
            else
                softComb = restored;
            end

            if decodedFrameIdx > cfg.startupFrames
                mIdx = decodedFrameIdx - cfg.startupFrames;
                softAll(:, mIdx) = softComb;
            end
        end
    end
end
info = struct('meanAgcGain2', mean(agcGains2));
end
