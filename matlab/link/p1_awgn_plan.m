function jobs = p1_awgn_plan()
% Return P1 AWGN verification and candidate-L sweep jobs:
%   1) genie_check: old vs new channel amplitudes at {1.0, 2.0, 3.0} dB (6 jobs)
%   2) awgn_ma: candidate ma_sym L in {15, 31, 61, 127, 255} across 2.5:0.25:3.5 dB (25 jobs)
jobs = struct('id', {}, 'group', {}, 'label', {}, 'EbNoDb', {}, ...
    'measureFrames', {}, 'blockSec', {}, 'seed', {}, 'overrides', {});
idx = 0;

% 1) Old vs new amplitudes Genie BER invariance check in AWGN
checkSnrs = [1.0, 2.0, 3.0];
for k = 1:numel(checkSnrs)
    snr = checkSnrs(k);
    sd = 20265000 + k * 17;
    idx = idx + 1;
    jobs(idx) = make_awgn_job(idx, 'genie_old', 'old_ratio', snr, 3000, 1.0, sd, ...
        struct('pilotAmplitude', 0.5, 'syncAmplitude', 0.25, 'trafficAmplitude', 1.0, ...
               'pilotFilterMode', 'ma_sym', 'pilotFilterLen', 127));
    idx = idx + 1;
    jobs(idx) = make_awgn_job(idx, 'genie_new', 'new_ratio', snr, 3000, 1.0, sd, ...
        struct('pilotFilterMode', 'ma_sym', 'pilotFilterLen', 127));
end

% 2) Candidate ma_sym lengths in AWGN around BER=1e-3 (new default ratios)
awgnSnrs = [2.5, 2.75, 3.0, 3.25, 3.5];
maLens = [15, 31, 61, 127, 255, 383, 767];
for li = 1:numel(maLens)
    L = maLens(li);
    for k = 1:numel(awgnSnrs)
        snr = awgnSnrs(k);
        sd = 20265100 + k * 17; % paired across L at each SNR
        idx = idx + 1;
        jobs(idx) = make_awgn_job(idx, 'awgn_ma', sprintf('ma_sym_%d', L), snr, 3000, 1.0, sd, ...
            struct('pilotFilterMode', 'ma_sym', 'pilotFilterLen', L));
    end
end
end

function j = make_awgn_job(id, group, label, EbNoDb, measureFrames, blockSec, seed, extra)
ov = extra;
ov.channelMode = 'awgn';
ov.pathDelays = 2;
ov.pathPowers = 1;
ov.maxFingers = 1;
ov.EbNoDb = EbNoDb;
ov.measureFrames = measureFrames;
ov.seed = seed;
ov.runGenie = true;
ov.runFrozenH = false;
ov.runNormMrc = false;

j = struct('id', id, 'group', group, 'label', label, 'EbNoDb', EbNoDb, ...
    'measureFrames', measureFrames, 'blockSec', blockSec, 'seed', seed, 'overrides', ov);
end
