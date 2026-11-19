function res = run_l1_smoke(outDir)
% Run L1 smoke evidence suite and save MAT/CSV summaries under results/link-realism/.
if nargin < 1 || isempty(outDir)
    outDir = fullfile('results', 'link-realism');
end
if ~isfolder(outDir), mkdir(outDir); end
addpath(fileparts(mfilename('fullpath')));

res = struct();

%% 1. Fading generator check (30 km/h, 30 s continuous)
fprintf('=== 1. Fading Generator Check (30 km/h, 30 s) ===\n');
cfgStat = link_config(struct('channelMode', 'rayleigh', 'speedKmh', 30, ...
    'pathDelays', [2; 7], 'pathPowers', [1; 0.36], 'seed', 20261119));
st = link_fading_init(cfgStat);
nFramesStat = 1500; % 30 s
hSymAll = complex(zeros(nFramesStat * cfgStat.symbolsPerFrame, 2));
for f = 1:nFramesStat
    [~, hSym, st] = link_fading_step(st, cfgStat.samplesPerFrame, 64 * cfgStat.samplesPerChip);
    hSymAll((f-1)*cfgStat.symbolsPerFrame + (1:cfgStat.symbolsPerFrame), :) = hSym;
end
fsSym = cfgStat.chipRate / 64;
powMeas = mean(abs(hSymAll).^2, 1);
powTarget = cfgStat.pathPowers.';
crossCorr = abs(mean(hSymAll(:,1) .* conj(hSymAll(:,2)))) / sqrt(powMeas(1)*powMeas(2));

ksStat = zeros(1, 2);
deepFade10 = zeros(1, 2);
for k = 1:2
    env = sort(abs(hSymAll(:, k)));
    empCdf = (1:numel(env)).' / numel(env);
    rayCdf = 1 - exp(-(env.^2) / powTarget(k));
    ksStat(k) = max(abs(empCdf - rayCdf));
    deepFade10(k) = mean(abs(hSymAll(:, k)).^2 < 0.1 * powTarget(k));
end

lagMs = [0; 5; 10; 15; 20; 30; 50];
lagSyms = round(lagMs * 1e-3 * fsSym);
acfTheory = besselj(0, 2*pi*cfgStat.dopplerHz * (lagSyms / fsSym));
acfMeas = zeros(numel(lagMs), 2);
for i = 1:numel(lagMs)
    L = lagSyms(i);
    for k = 1:2
        acfMeas(i, k) = real(mean(hSymAll(1:end-L, k) .* conj(hSymAll(1+L:end, k)))) / powMeas(k);
    end
end
fadingAcfTable = table(lagMs, acfTheory, acfMeas(:,1), acfMeas(:,2), ...
    acfMeas(:,1) - acfTheory, acfMeas(:,2) - acfTheory, ...
    'VariableNames', {'LagMs','J0Theory','Path1ACF','Path2ACF','Path1Err','Path2Err'});
writetable(fadingAcfTable, fullfile(outDir, 'fading_acf.csv'));
disp(fadingAcfTable);
fprintf('Powers: meas=[%.4f, %.4f], target=[%.4f, %.4f], KS=[%.4f, %.4f], deepFade(-10dB)=[%.4f, %.4f] (theory 0.0952), crossCorr=%.4f\n\n', ...
    powMeas(1), powMeas(2), powTarget(1), powTarget(2), ksStat(1), ksStat(2), deepFade10(1), deepFade10(2), crossCorr);
res.fading = struct('powMeas', powMeas, 'powTarget', powTarget, 'ksStat', ksStat, ...
    'deepFade10', deepFade10, 'crossCorr', crossCorr, 'acfTable', fadingAcfTable);

%% 2. AWGN single-path vs baseline-results.md
fprintf('=== 2. AWGN Single-Path vs Baseline ===\n');
awgnEbNo = [1.0; 2.0; 3.0; 4.0];
% Reference values from ai_docs/design/baseline-results.md (768,000 bits/point)
baseBer = [0.05488672; 0.007845052; 0.001204427; 0.0002643229];
nA = numel(awgnEbNo);
awgnTrackBer = zeros(nA, 1);
awgnGenieBer = zeros(nA, 1);
awgnTrackErr = zeros(nA, 1);
awgnGenieErr = zeros(nA, 1);
awgnBits = zeros(nA, 1);
awgnLock = zeros(nA, 1);
awgnSecPerSim = zeros(nA, 1);

for i = 1:nA
    cfgA = link_config(struct('channelMode', 'awgn', 'pathDelays', 2, 'pathPowers', 1, ...
        'maxFingers', 1, 'EbNoDb', awgnEbNo(i), 'seed', 20261119 + i*1000, ...
        'startupFrames', 5, 'measureFrames', 400, 'runGenie', true, 'runFrozenH', false));
    r = link_run(cfgA);
    awgnTrackBer(i) = r.trackBer;
    awgnGenieBer(i) = r.genieBer;
    awgnTrackErr(i) = r.trackErrors;
    awgnGenieErr(i) = r.genieErrors;
    awgnBits(i) = r.measuredBits;
    awgnLock(i) = r.fingerExactFrac;
    awgnSecPerSim(i) = r.secPerSimSec;
end
awgnTable = table(awgnEbNo, awgnBits, baseBer, awgnGenieBer, awgnTrackBer, ...
    awgnGenieErr, awgnTrackErr, awgnLock, awgnSecPerSim, ...
    'VariableNames', {'EbNoDb','Bits','BaselineBER','GenieBER','TrackBER', ...
    'GenieErr','TrackErr','ExactLockFrac','SecPerSimSec'});
writetable(awgnTable, fullfile(outDir, 'awgn_vs_baseline.csv'));
disp(awgnTable);
res.awgnTable = awgnTable;

%% 3. Rayleigh 2-path at 30 km/h (geometries [2, 7] and [2, 7.5])
fprintf('=== 3. Rayleigh 2-Path (30 km/h, power 1:0.36) ===\n');
rayEbNo = [2; 4; 6; 8];
geoms = {[2; 7], [2; 7.5]};
geomNames = {'int_2_7', 'half_2_7p5'};
rows = {};
for g = 1:numel(geoms)
    for i = 1:numel(rayEbNo)
        cfgR = link_config(struct('channelMode', 'rayleigh', 'speedKmh', 30, ...
            'pathDelays', geoms{g}, 'pathPowers', [1; 0.36], ...
            'EbNoDb', rayEbNo(i), 'seed', 20261119 + g*10000 + i*1000, ...
            'startupFrames', 5, 'measureFrames', 500, ...
            'runGenie', true, 'runFrozenH', true));
        r = link_run(cfgR);
        % Startup lock frame: first frame with 2 active fingers
        f2 = find(sum(r.fingerActiveTrace, 2) >= 2, 1, 'first');
        if isempty(f2), f2 = NaN; end
        rows(end+1, :) = {geomNames{g}, rayEbNo(i), r.measuredBits, ...
            r.genieBer, r.trackBer, r.frozenBer, ...
            r.genieErrors, r.trackErrors, r.frozenErrors, ...
            r.fingerExactFrac, r.fingerWithin1Frac, r.fingerMeanActive, ...
            r.reassignmentCount, f2, r.agcSteadyStdDb, r.secPerSimSec}; %#ok<AGROW>
    end
end
rayTable = cell2table(rows, 'VariableNames', { ...
    'Geometry','EbNoDb','Bits','GenieBER','TrackBER','FrozenHBER', ...
    'GenieErr','TrackErr','FrozenHErr', ...
    'ExactDelayFrac','Within1DelayFrac','MeanActiveFingers', ...
    'Reassignments','First2FingerFrame','AgcSteadyStdDb','SecPerSimSec'});
writetable(rayTable, fullfile(outDir, 'rayleigh_30kmh.csv'));
disp(rayTable);
res.rayTable = rayTable;

%% 4. Pure tracking runtime benchmark (without genie/frozen-h overhead)
fprintf('=== 4. Runtime Benchmark (tracking only, 10 s Rayleigh 30 km/h) ===\n');
cfgBench = link_config(struct('channelMode', 'rayleigh', 'speedKmh', 30, ...
    'pathDelays', [2; 7], 'pathPowers', [1; 0.36], 'EbNoDb', 6, ...
    'startupFrames', 5, 'measureFrames', 500, 'runGenie', false, 'runFrozenH', false));
rBench = link_run(cfgBench);
fprintf('Tracking-only runtime: %.2f s wall for %.2f s sim -> %.3f s/sim-sec (%.2f ms/frame)\n', ...
    rBench.elapsedSeconds, rBench.simSeconds, rBench.secPerSimSec, ...
    1000 * rBench.elapsedSeconds / (cfgBench.startupFrames + cfgBench.measureFrames));
res.runtimeTrackOnly = struct('elapsedSeconds', rBench.elapsedSeconds, ...
    'simSeconds', rBench.simSeconds, 'secPerSimSec', rBench.secPerSimSec);

save(fullfile(outDir, 'l1_smoke.mat'), 'res');
fprintf('L1 smoke evidence saved to %s\n', outDir);
end
