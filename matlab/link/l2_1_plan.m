function jobs = l2_1_plan()
% Return the list of L2.1 tuning jobs:
%   1) Pilot filter sweep: speeds {3, 30, 100} km/h x (5 ma_sym + 5 iir) = 30 jobs
%   2) Local genie slope points (+/-1 dB around operating Eb/N0) = 6 jobs
%   3) Searcher period sweep: speeds {3, 100} km/h x P in {1, 2, 5} = 6 jobs
speeds = [3, 30, 100];
ebnos  = [8.5, 7.0, 5.0];
frames = [10000, 3000, 3000];     % 200 s (>1000*Tc=190.4 s) at 3 km/h; 60 s at 30/100 km/h
blocks = [2.0, 1.0, 1.0];         % block bootstrap length (s) >= 1 s
seeds  = [20262101, 20262201, 20262301];

maLens = [15, 31, 61, 127, 255];
iirAlphas = [1/8, 1/16, 1/32, 1/64, 1/128];

jobs = struct('id', {}, 'group', {}, 'label', {}, 'speedKmh', {}, 'EbNoDb', {}, ...
    'measureFrames', {}, 'blockSec', {}, 'seed', {}, 'overrides', {});
idx = 0;

% 1) Pilot filter sweep
for s = 1:numel(speeds)
    for k = 1:numel(maLens)
        L = maLens(k);
        idx = idx + 1;
        jobs(idx) = make_job(idx, 'pilot', sprintf('ma_sym_%d', L), ...
            speeds(s), ebnos(s), frames(s), blocks(s), seeds(s), ...
            struct('pilotFilterMode', 'ma_sym', 'pilotFilterLen', L));
    end
    for k = 1:numel(iirAlphas)
        a = iirAlphas(k);
        idx = idx + 1;
        jobs(idx) = make_job(idx, 'pilot', sprintf('iir_1_%d', round(1/a)), ...
            speeds(s), ebnos(s), frames(s), blocks(s), seeds(s), ...
            struct('pilotFilterMode', 'iir', 'pilotIirAlpha', a));
    end
end

% 2) Local genie slope points (+/- 1 dB around operating point)
for s = 1:numel(speeds)
    for delta = [-1.0, 1.0]
        idx = idx + 1;
        jobs(idx) = make_job(idx, 'slope', sprintf('slope_%+.1fdB', delta), ...
            speeds(s), ebnos(s) + delta, frames(s), blocks(s), seeds(s), ...
            struct('pilotFilterMode', 'ma_sym', 'pilotFilterLen', 61));
    end
end

% 3) Searcher period sweep at 3 and 100 km/h (constant averaging memory tau = 0.1231 s)
periods = [1, 2, 5];
beta1 = 0.15;
for s = [1, 3]
    for p = periods
        betaP = 1 - (1 - beta1)^p;
        idx = idx + 1;
        jobs(idx) = make_job(idx, 'search', sprintf('P%d', p), ...
            speeds(s), ebnos(s), frames(s), blocks(s), seeds(s), ...
            struct('pilotFilterMode', 'ma_sym', 'pilotFilterLen', 61, ...
                   'searchPeriodFrames', p, 'searchAvgBeta', betaP));
    end
end
end

function j = make_job(id, group, label, speedKmh, EbNoDb, measureFrames, blockSec, seed, extra)
ov = extra;
ov.channelMode = 'rayleigh';
ov.pathDelays = [2; 7];
ov.pathPowers = [1; 0.36];
ov.speedKmh = speedKmh;
ov.EbNoDb = EbNoDb;
ov.measureFrames = measureFrames;
ov.seed = seed;
ov.runGenie = true;
ov.runFrozenH = false;
ov.runNormMrc = false;

j = struct('id', id, 'group', group, 'label', label, 'speedKmh', speedKmh, ...
    'EbNoDb', EbNoDb, 'measureFrames', measureFrames, 'blockSec', blockSec, ...
    'seed', seed, 'overrides', ov);
end
