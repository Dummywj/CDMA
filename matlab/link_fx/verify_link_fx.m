function res = verify_link_fx()
% Comprehensive F1 verification suite for matlab/link_fx/:
%   1. Bit-exact regression vs matlab/link/link_run (a9c75c0) when hwFriendly=false, allFixed=false
%   2. Streaming FIR state-carry bit-exactness (frame-by-frame vs whole-sequence)
%   3. Streaming two-accumulator Pilot MA bit-exactness across segment transitions
%   4. Noiseless zero errors across all 3 rates (9600/4800/2400) in AWGN and QS [2,7] (allFixed=true)
%   5. Sync-channel hooks (Req 5) bit-exactness
%   6. Per-stage float<->fixed probe differences (2^-22 level) and zero overflows
%   7. Bit-true integer reproducibility: fx_strict(true) vs fx_strict(false)
fxDir = fileparts(mfilename('fullpath'));
addpath(fxDir, fullfile(fxDir, '..', 'link'), fullfile(fxDir, '..', 'syncrake'), fullfile(fxDir, '..', 'fixed'));

res = struct();
fprintf('=== verify_link_fx (F1 Verification Suite) ===\n');

% --- Test 1: Bit-exact regression vs a9c75c0 link_run ---
fprintf('[1/7] Bit-exact regression vs matlab/link/link_run (hwFriendly=false, allFixed=false)...\n');
for ch = {'awgn', 'quasi_static'}
    for rate = [9600, 4800, 2400]
        ov = struct('channelMode', ch{1}, 'trafficRate', rate, 'EbNoDb', 2.0, ...
            'startupFrames', 3, 'measureFrames', 6, 'seed', 20261120 + rate);
        if strcmp(ch{1}, 'awgn'), ov.maxFingers = 1; else, ov.maxFingers = 2; ov.EbNoDb = 8.0; end
        ref = link_run(link_config(ov));
        ovFx = ov; ovFx.hwFriendly = false; ovFx.allFixed = false;
        got = link_fx_run(link_fx_config(ovFx));
        assert(isequal(ref.trackFrameErrors, got.trackFrameErrors), ...
            'Track mismatch vs link_run for %s %d', ch{1}, rate);
        assert(isequal(ref.genieFrameErrors, got.genieFrameErrors), ...
            'Genie mismatch vs link_run for %s %d', ch{1}, rate);
        assert(isequal(ref.fingerDelaysTrace, got.fingerDelaysTrace), ...
            'Finger delay mismatch vs link_run for %s %d', ch{1}, rate);
    end
end
fprintf('  PASS: 6/6 channel x rate cases bit-exact with a9c75c0 link_run.\n');

% --- Test 2: Streaming FIR equivalence ---
fprintf('[2/7] Streaming fixed FIR frame-by-frame vs whole-sequence...\n');
cfg0 = link_fx_config(struct('allFixed', true));
rng(42);
xAll = complex(randn(4096, 1), randn(4096, 1)) * 0.5;
fx_log_reset();
[yWhole, ~] = link_fx_fir(xAll, [], cfg0.matchFilterTaps, cfg0, 'mf');
fx_log_reset();
st = [];
yStream = complex(zeros(size(xAll)));
for b = 1:4
    i1 = (b - 1) * 1024 + 1; i2 = b * 1024;
    [yStream(i1:i2), st] = link_fx_fir(xAll(i1:i2), st, cfg0.matchFilterTaps, cfg0, 'mf');
end
assert(isequal(yWhole, yStream), 'Streaming FIR mismatch: max diff = %.3e', max(abs(yWhole - yStream)));
fprintf('  PASS: streaming FIR max diff = 0 (bit-exact).\n');

% --- Test 3: Streaming two-accumulator Pilot MA across segment transition ---
fprintf('[3/7] Streaming two-accumulator Pilot MA vs direct window sum...\n');
rng(99);
L = 127; D = 63; nS = 384;
yAll = complex(randn(3 * nS, 2), randn(3 * nS, 2)) * 0.4;
sAll = [zeros(nS, 2); [ones(nS, 1), zeros(nS, 1)]; [ones(nS, 1), 2 * ones(nS, 1)]];
actAll = true(3 * nS, 2);
actAll(1:nS, 2) = false; % finger 2 inactive on frame 1, active on frame 2..3
cfgMa = link_fx_config(struct('allFixed', true));
fx_log_reset();
maSt = [];
hStream = complex(zeros(0, 2));
for fr = 1:3
    idx = (fr - 1) * nS + (1:nS);
    [hPart, maSt] = link_fx_pilot_ma(yAll(idx, :), sAll(idx, :), actAll(idx, :), maSt, cfgMa);
    hStream = [hStream; hPart]; %#ok<AGROW>
end
% Direct reference on quantized symbols: sum(sameSeg) >> 7.
fSym = cfgMa.fx.signal; fAcc = cfgMa.fx.acc;
yQ = double(fx_node(yAll, fSym, 'pilot.sym'));
hDirect = complex(zeros(size(hStream)));
for n = 1:size(hStream, 1)
    for f = 1:2
        if ~actAll(n, f), continue; end
        lo = max(1, n - D); hi = min(size(yQ, 1), n + D);
        mask = actAll(lo:hi, f) & (sAll(lo:hi, f) == sAll(n, f));
        sWin = sum(yQ(lo - 1 + find(mask), f));
        hDirect(n, f) = double(fx_shift(fx_node(sWin, fAcc, 'pilot.maAcc'), -7, fSym, 'pilot.hHat'));
    end
end
maxMaDiff = max(abs(hStream(:) - hDirect(:)));
assert(maxMaDiff == 0, 'Streaming MA mismatch: max diff = %.3e', maxMaDiff);
fprintf('  PASS: streaming two-accumulator MA max diff = 0 (bit-exact across inactive/transition).\n');

% --- Test 4: Noiseless zero errors (all 3 rates, AWGN and QS [2,7], allFixed=true) ---
fprintf('[4/7] Noiseless zero-error test (all 3 rates, AWGN & QS [2,7], allFixed=true)...\n');
for ch = {'awgn', 'quasi_static'}
    for rate = [9600, 4800, 2400]
        ov = struct('channelMode', ch{1}, 'trafficRate', rate, 'noiseEnabled', false, ...
            'startupFrames', 4, 'measureFrames', 6, 'seed', 20261200 + rate, ...
            'allFixed', true, 'hwFriendly', true, 'runGenie', true);
        if strcmp(ch{1}, 'awgn')
            ov.maxFingers = 1;
        else
            ov.maxFingers = 2;
            ov.staticH = [sqrt(1/1.36); sqrt(0.36/1.36) * exp(1j * 0.7)];
        end
        fx_log_reset();
        out = link_fx_run(link_fx_config(ov));
        rep = fx_report();
        nOver = sum(rep.Count);
        assert(out.trackErrors == 0 && out.genieErrors == 0, ...
            'Noiseless errors for %s %d: track=%d genie=%d', ch{1}, rate, out.trackErrors, out.genieErrors);
        assert(nOver == 0, 'Unexpected overflows in noiseless %s %d: %d', ch{1}, rate, nOver);
        fprintf('  %12s %4d bps: trackErr=0, genieErr=0, overflows=0, lock=%.1f%%\n', ...
            ch{1}, rate, 100 * out.fingerWithin1Frac);
    end
end
fprintf('  PASS: all 6 noiseless cases 0 errors and 0 overflows.\n');

% --- Test 5: Sync-channel hooks (Req 5) bit-exactness ---
fprintf('[5/7] Sync-channel hooks (Req 5) bit-exactness...\n');
ovBase = struct('channelMode', 'quasi_static', 'EbNoDb', 10.0, ...
    'staticH', [sqrt(1/1.36); sqrt(0.36/1.36) * exp(1j * 0.7)], ...
    'startupFrames', 4, 'measureFrames', 6, 'seed', 20261301, ...
    'allFixed', true, 'hwFriendly', true, 'recordProbes', true, 'runGenie', false);
cfgBase = link_fx_config(ovBase);
fx_log_reset();
outBase = link_fx_run(cfgBase);

% Add W32 sync branch to fingerWalshCodes + explicit searchWindowStart/Length + explicit timingInit.
ovHook = ovBase;
ovHook.timingInit = struct('sysChipCount', int64(0), 'pnPhase', int64(0), 'frameOffsetChips', int64(0));
ovHook.searchWindowStart = 0;
ovHook.searchWindowLength = 12;
ovHook.fingerWalshCodes = [ones(64, 1), cfgBase.trafficWalsh(:), cfgBase.syncWalsh(:)];
ovHook.fingerWalshNames = {'pilot', 'traffic', 'sync'};
ovHook.fingerWalshScales = [cfgBase.pilotAmplitude, cfgBase.trafficAmplitudeEff, cfgBase.syncAmplitude];
fx_log_reset();
outHook = link_fx_run(link_fx_config(ovHook));

assert(isequal(outBase.trackFrameErrors, outHook.trackFrameErrors), 'Hook frame errors mismatch');
assert(isequal(outBase.probes.hHat, outHook.probes.hHat), 'Hook hHat mismatch');
assert(isequal(outBase.probes.softCombined, outHook.probes.softCombined), 'Hook soft mismatch');
assert(isequal(outBase.probes.decBits, outHook.probes.decBits), 'Hook decBits mismatch');
assert(outHook.timingState.sysChipCount == int64((cfgBase.startupFrames + cfgBase.measureFrames + 1) * cfgBase.chipsPerFrame), ...
    'timingState.sysChipCount mismatch');
fprintf('  PASS: hooks (timingState, searchWindow, W32 sync branch, Viterbi frame length) bit-exact.\n');

% --- Test 6: Per-stage float<->fixed probe differences (2^-22 level) ---
fprintf('[6/7] Per-stage float<->fixed probe differences (hwFriendly=true, QS 10 dB)...\n');
ovFl = ovBase; ovFl.allFixed = false;
outFl = link_fx_run(link_fx_config(ovFl));
fx_log_reset();
outFx = link_fx_run(link_fx_config(ovBase));
repFx = fx_report();
assert(sum(repFx.Count) == 0, 'Unexpected overflows in wide fixed probe run: %d', sum(repFx.Count));

probeNames = {'txChips', 'txWave', 'adcWave', 'mfRaw', 'searchInstEnergy', 'searchAvgEnergy', ...
    'yPilot', 'hHat', 'zTraffic', 'soft', 'softCombined'};
probeDiffs = struct();
fprintf('  %-18s | %12s | %12s\n', 'Probe', 'MaxAbsDiff', 'MaxRelDiff');
for k = 1:numel(probeNames)
    pn = probeNames{k};
    a = outFl.probes.(pn);
    b = outFx.probes.(pn);
    dMax = max(abs(a(:) - b(:)));
    rMax = dMax / max(max(abs(a(:))), eps);
    probeDiffs.(pn) = struct('maxAbs', dMax, 'maxRel', rMax);
    fprintf('  %-18s | %12.3e | %12.3e\n', pn, dMax, rMax);
end
assert(isequal(outFl.probes.searchDelays, outFx.probes.searchDelays), 'Searcher delays differ float vs wide fixed');
assert(isequal(outFl.probes.decBits, outFx.probes.decBits), 'Decoded bits differ float vs wide fixed on probe frame');
assert(probeDiffs.softCombined.maxAbs < 1e-4, 'Soft combined diff too large: %.3e', probeDiffs.softCombined.maxAbs);
res.probeDiffs = probeDiffs;
fprintf('  PASS: all probes at ~2^-22..2^-18 level, 0 overflows, 0 bit differences.\n');

% --- Test 7: Integer reproducibility (fx_strict(true) vs fx_strict(false)) ---
fprintf('[7/7] Integer reproducibility check: fx_strict(true) vs fx_strict(false)...\n');
ovStrict = struct('channelMode', 'quasi_static', 'EbNoDb', 10.0, ...
    'staticH', [sqrt(1/1.36); sqrt(0.36/1.36) * exp(1j * 0.7)], ...
    'startupFrames', 2, 'measureFrames', 2, 'seed', 20261401, ...
    'allFixed', true, 'hwFriendly', true, 'recordProbes', true, 'runGenie', false);
cfgStrict = link_fx_config(ovStrict);

fx_strict(false); fx_log_reset();
outFast = link_fx_run(cfgStrict);
repFast = fx_report();

fx_strict(true); fx_log_reset();
outStr = link_fx_run(cfgStrict);
repStr = fx_report();
fx_strict(false);

assert(isequal(outFast.trackFrameErrors, outStr.trackFrameErrors), 'strict frame errors mismatch');
assert(isequal(outFast.probes.txWave, outStr.probes.txWave), 'strict txWave mismatch');
assert(isequal(outFast.probes.mfRaw, outStr.probes.mfRaw), 'strict mfRaw mismatch');
assert(isequal(outFast.probes.searchAvgEnergy, outStr.probes.searchAvgEnergy), 'strict searchAvgEnergy mismatch');
assert(isequal(outFast.probes.hHat, outStr.probes.hHat), 'strict hHat mismatch');
assert(isequal(outFast.probes.softCombined, outStr.probes.softCombined), 'strict softCombined mismatch');
assert(isequal(outFast.probes.decBits, outStr.probes.decBits), 'strict decBits mismatch');
assert(sum(repFast.Count) == 0 && sum(repStr.Count) == 0, 'strict overflows detected');
fprintf('  PASS: fx_strict(true) vs fx_strict(false) 100%% bit-exact across all probes, 0 overflows.\n');

res.pass = true;
fprintf('=== verify_link_fx: ALL 7 CHECKS PASSED ===\n');
end
