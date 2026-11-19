function jobs = l2_2_plan()
% Return the full L2.2 BER/FER curve job list using the L2.1 default (ma_sym L=127, P=1, beta=0.15).
jobs = struct('id', {}, 'curve', {}, 'channelMode', {}, 'speedKmh', {}, ...
    'geomLabel', {}, 'powerLabel', {}, 'EbNoDb', {}, 'measureFrames', {}, ...
    'blockSec', {}, 'seed', {}, 'overrides', {});
idx = 0;

% 1) Single-path AWGN: 0:0.25:4 dB, 3000 frames (60 s)
awgnSnrs = 0:0.25:4.0;
for k = 1:numel(awgnSnrs)
    idx = idx + 1;
    ov = struct('channelMode', 'awgn', 'pathDelays', 2, 'pathPowers', 1, ...
        'maxFingers', 1, 'EbNoDb', awgnSnrs(k), 'measureFrames', 3000, ...
        'seed', 20263000 + k*17, 'runGenie', true, 'runFrozenH', false, 'runNormMrc', false);
    jobs(idx) = struct('id', idx, 'curve', 'awgn_default', 'channelMode', 'awgn', ...
        'speedKmh', 0, 'geomLabel', '[2]', 'powerLabel', '1', 'EbNoDb', awgnSnrs(k), ...
        'measureFrames', 3000, 'blockSec', 1.0, 'seed', ov.seed, 'overrides', ov);
end

% 2) AWGN L=383 (20 ms, 1 full frame) comparison around 1-3.5 dB
awgnBestSnrs = [1.0, 2.0, 2.75, 3.0, 3.25, 3.5];
for k = 1:numel(awgnBestSnrs)
    idx = idx + 1;
    % Match seed of corresponding awgn_default point for paired comparison
    matchIdx = find(abs(awgnSnrs - awgnBestSnrs(k)) < 1e-9, 1);
    ov = struct('channelMode', 'awgn', 'pathDelays', 2, 'pathPowers', 1, ...
        'maxFingers', 1, 'pilotFilterMode', 'ma_sym', 'pilotFilterLen', 383, ...
        'EbNoDb', awgnBestSnrs(k), 'measureFrames', 3000, ...
        'seed', 20263000 + matchIdx*17, 'runGenie', true, 'runFrozenH', false, 'runNormMrc', false);
    jobs(idx) = struct('id', idx, 'curve', 'awgn_L383', 'channelMode', 'awgn', ...
        'speedKmh', 0, 'geomLabel', '[2]', 'powerLabel', '1', 'EbNoDb', awgnBestSnrs(k), ...
        'measureFrames', 3000, 'blockSec', 1.0, 'seed', ov.seed, 'overrides', ov);
end

% 3) Two-path Rayleigh + AWGN: speeds {3, 30, 100} x geoms {[2,7], [2,7.5]}, power 1:0.36
rayConfigs = {
    'ray_3_2_7',    3,   [2; 7],   '[2,7]',   [1; 0.36], '1:0.36', [4 6 8 10 12 14 16], 10000, 2.0, 20263100;
    'ray_3_2_75',   3,   [2; 7.5], '[2,7.5]', [1; 0.36], '1:0.36', [4 6 8 10 12 14 16], 10000, 2.0, 20263200;
    'ray_30_2_7',   30,  [2; 7],   '[2,7]',   [1; 0.36], '1:0.36', [2 4 6 8 10 12],     3000,  1.0, 20263300;
    'ray_30_2_75',  30,  [2; 7.5], '[2,7.5]', [1; 0.36], '1:0.36', [2 4 6 8 10 12],     3000,  1.0, 20263400;
    'ray_100_2_7',  100, [2; 7],   '[2,7]',   [1; 0.36], '1:0.36', [2 4 6 8 10],        3000,  1.0, 20263500;
    'ray_100_2_75', 100, [2; 7.5], '[2,7.5]', [1; 0.36], '1:0.36', [2 4 6 8 10],        3000,  1.0, 20263600;
    'ray_30_eq_2_7',30,  [2; 7],   '[2,7]',   [0.5; 0.5],'0.5:0.5',[2 4 6 8 10 12],     3000,  1.0, 20263700;
};

for c = 1:size(rayConfigs, 1)
    cName = rayConfigs{c, 1};
    v     = rayConfigs{c, 2};
    dly   = rayConfigs{c, 3};
    gLbl  = rayConfigs{c, 4};
    pwr   = rayConfigs{c, 5};
    pLbl  = rayConfigs{c, 6};
    snrs  = rayConfigs{c, 7};
    nFr   = rayConfigs{c, 8};
    bSec  = rayConfigs{c, 9};
    sBase = rayConfigs{c, 10};
    for k = 1:numel(snrs)
        idx = idx + 1;
        ov = struct('channelMode', 'rayleigh', 'pathDelays', dly, 'pathPowers', pwr, ...
            'speedKmh', v, 'EbNoDb', snrs(k), 'measureFrames', nFr, ...
            'seed', sBase + k*19, 'runGenie', true, 'runFrozenH', false, 'runNormMrc', false);
        jobs(idx) = struct('id', idx, 'curve', cName, 'channelMode', 'rayleigh', ...
            'speedKmh', v, 'geomLabel', gLbl, 'powerLabel', pLbl, 'EbNoDb', snrs(k), ...
            'measureFrames', nFr, 'blockSec', bSec, 'seed', ov.seed, 'overrides', ov);
    end
end
end
