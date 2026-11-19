function jobs = l2_3_plan()
% Return the L2.3 ablation job list:
%   1) 30 km/h, [2,7], Eb/N0 in {4, 6, 8} dB: paired Genie, Tracking (unnorm MRC),
%      Tracking (norm MRC), and Frozen-h (3 jobs, 60 s each).
%   2) 3 km/h, [2,7], Eb/N0 = 8 dB, 6 seeds x {periodic re-search, frozen searcher}
%      (12 jobs, 200 s each).
jobs = struct('id', {}, 'group', {}, 'label', {}, 'speedKmh', {}, 'EbNoDb', {}, ...
    'measureFrames', {}, 'blockSec', {}, 'seed', {}, 'overrides', {});
idx = 0;

% 1) MRC normalization + Frozen-h ablations at 30 km/h
snrs30 = [4, 6, 8];
for k = 1:numel(snrs30)
    idx = idx + 1;
    ov = struct('channelMode', 'rayleigh', 'pathDelays', [2; 7], 'pathPowers', [1; 0.36], ...
        'speedKmh', 30, 'EbNoDb', snrs30(k), 'measureFrames', 3000, ...
        'seed', 20264000 + k*23, 'runGenie', true, 'runFrozenH', true, 'runNormMrc', true);
    jobs(idx) = struct('id', idx, 'group', 'mrc', 'label', sprintf('mrc_%ddB', snrs30(k)), ...
        'speedKmh', 30, 'EbNoDb', snrs30(k), 'measureFrames', 3000, 'blockSec', 1.0, ...
        'seed', ov.seed, 'overrides', ov);
end

% 2) Searcher periodic vs frozen-after-startup at 3 km/h across 6 seeds
seeds3 = 20264101:20264106;
for s = 1:numel(seeds3)
    for frozen = [false, true]
        idx = idx + 1;
        if frozen
            lbl = sprintf('seed%d_frozen', s);
        else
            lbl = sprintf('seed%d_periodic', s);
        end
        ov = struct('channelMode', 'rayleigh', 'pathDelays', [2; 7], 'pathPowers', [1; 0.36], ...
            'speedKmh', 3, 'EbNoDb', 8.0, 'measureFrames', 10000, ...
            'seed', seeds3(s), 'runGenie', true, 'runFrozenH', false, 'runNormMrc', false, ...
            'freezeSearcherAfterStartup', frozen);
        jobs(idx) = struct('id', idx, 'group', 'searcher', 'label', lbl, ...
            'speedKmh', 3, 'EbNoDb', 8.0, 'measureFrames', 10000, 'blockSec', 2.0, ...
            'seed', seeds3(s), 'overrides', ov);
    end
end
end
