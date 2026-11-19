function report = verify_link()
% Verify continuous streaming link alignment, noiseless zero-BER, fading statistics,
% and block-boundary continuity.
addpath(fileparts(mfilename('fullpath')));
report = struct();

%% 1. Fading continuity across block boundaries
cfgF = link_config(struct('channelMode', 'rayleigh', 'speedKmh', 30, 'seed', 12345));
st1 = link_fading_init(cfgF);
st2 = link_fading_init(cfgF);
N = cfgF.samplesPerFrame;
sps = 64 * cfgF.samplesPerChip;
[hAll, ~, ~] = link_fading_step(st1, 4 * N, sps);
hCat = complex(zeros(4 * N, numel(cfgF.pathDelays)));
for f = 1:4
    [hf, ~, st2] = link_fading_step(st2, N, sps);
    hCat((f-1)*N + (1:N), :) = hf;
end
contDiff = max(abs(hAll(:) - hCat(:)));
assert(contDiff < 1e-13, 'Fading block-boundary discontinuity: %g', contDiff);
fprintf('Fading block continuity PASS (maxDiff = %.2e)\n', contDiff);
report.fadingContinuityMaxDiff = contDiff;

%% 2. Fading generator statistics (30 km/h, 30 s continuous)
cfgStat = link_config(struct('channelMode', 'rayleigh', 'speedKmh', 30, ...
    'pathDelays', [2; 7], 'pathPowers', [1; 0.36], 'seed', 20261119));
st = link_fading_init(cfgStat);
nFramesStat = 1500; % 30 s (~1580 coherence times at 30 km/h)
hSymAll = complex(zeros(nFramesStat * cfgStat.symbolsPerFrame, 2));
for f = 1:nFramesStat
    [~, hSym, st] = link_fading_step(st, cfgStat.samplesPerFrame, 64 * cfgStat.samplesPerChip);
    hSymAll((f-1)*cfgStat.symbolsPerFrame + (1:cfgStat.symbolsPerFrame), :) = hSym;
end
fsSym = cfgStat.chipRate / 64; % 19200 Hz
powMeas = mean(abs(hSymAll).^2, 1);
powTarget = cfgStat.pathPowers.';
powErr = abs(powMeas - powTarget) ./ powTarget;
assert(all(powErr < 0.05), 'Path power error too large: %s', mat2str(powErr));

% Cross-path correlation
crossCorr = abs(mean(hSymAll(:,1) .* conj(hSymAll(:,2)))) / sqrt(powMeas(1)*powMeas(2));
assert(crossCorr < 0.08, 'Cross-path correlation too high: %.4f', crossCorr);

% Envelope CDF vs Rayleigh CDF (KS statistic)
ksStat = zeros(1, 2);
for k = 1:2
    env = sort(abs(hSymAll(:, k)));
    empCdf = (1:numel(env)).' / numel(env);
    rayCdf = 1 - exp(-(env.^2) / powTarget(k));
    ksStat(k) = max(abs(empCdf - rayCdf));
    assert(ksStat(k) < 0.04, 'Rayleigh CDF KS stat too large on path %d: %.4f', k, ksStat(k));
end

% Autocorrelation vs J0(2*pi*fD*dt)
lagMs = [0 5 10 15 20 30 50];
lagSyms = round(lagMs * 1e-3 * fsSym);
acfTheory = besselj(0, 2*pi*cfgStat.dopplerHz * (lagSyms / fsSym));
acfMeas = zeros(numel(lagMs), 2);
for i = 1:numel(lagMs)
    L = lagSyms(i);
    for k = 1:2
        acfMeas(i, k) = real(mean(hSymAll(1:end-L, k) .* conj(hSymAll(1+L:end, k)))) / powMeas(k);
    end
end
acfMaxErr = max(abs(acfMeas - acfTheory(:)), [], 'all');
assert(acfMaxErr < 0.05, 'Autocorrelation max error vs J0 too large: %.4f', acfMaxErr);
fprintf('Fading stats PASS (pow=[%.4f, %.4f], KS=[%.4f, %.4f], crossCorr=%.4f, acfMaxErr=%.4f)\n', ...
    powMeas(1), powMeas(2), ksStat(1), ksStat(2), crossCorr, acfMaxErr);
report.fadingStats = struct('powMeas', powMeas, 'powTarget', powTarget, ...
    'ksStat', ksStat, 'crossCorr', crossCorr, 'lagMs', lagMs, ...
    'acfTheory', acfTheory, 'acfMeas', acfMeas, 'acfMaxErr', acfMaxErr);

%% 3. Noiseless end-to-end alignment across filter modes and geometries
modes = {'ma_sym', 'ma', 'iir'};
for m = 1:numel(modes)
    cfgA = link_config(struct('channelMode', 'awgn', 'pathDelays', 2, 'pathPowers', 1, ...
        'maxFingers', 1, 'noiseEnabled', false, 'pilotFilterMode', modes{m}, ...
        'startupFrames', 3, 'measureFrames', 10, 'runGenie', true, 'runFrozenH', true));
    r = link_run(cfgA);
    assert(r.trackErrors == 0 && r.genieErrors == 0 && r.frozenErrors == 0, ...
        'Noiseless AWGN failed for %s: track=%d genie=%d frozen=%d', ...
        modes{m}, r.trackErrors, r.genieErrors, r.frozenErrors);
    assert(r.fingerExactFrac == 1, 'Noiseless AWGN did not lock exact delay for %s', modes{m});
    fprintf('Noiseless AWGN (%s) PASS (0/%d errors, lock=100%%)\n', modes{m}, r.measuredBits);
end

geoms = {[2; 7], [2; 7.5]};
for g = 1:numel(geoms)
    cfgR = link_config(struct('channelMode', 'rayleigh', 'pathDelays', geoms{g}, ...
        'pathPowers', [1; 0.36], 'speedKmh', 30, 'noiseEnabled', false, ...
        'startupFrames', 5, 'measureFrames', 20, 'runGenie', true, 'runFrozenH', true));
    r = link_run(cfgR);
    assert(r.trackErrors == 0 && r.genieErrors == 0, ...
        'Noiseless Rayleigh %s failed: track=%d genie=%d', ...
        mat2str(geoms{g}.'), r.trackErrors, r.genieErrors);
    assert(r.fingerWithin1Frac >= 0.95, 'Noiseless Rayleigh lock too low: %.2f', r.fingerWithin1Frac);
    fprintf('Noiseless Rayleigh %s PASS (track=0/%d, genie=0/%d, frozen=%d/%d, lock+-1=%.1f%%)\n', ...
        mat2str(geoms{g}.'), r.measuredBits, r.measuredBits, r.frozenErrors, r.measuredBits, 100*r.fingerWithin1Frac);
end

fprintf('verify_link ALL PASS\n');
end
