function jobs = p4_awgn_plan()
% Return P4 AWGN curve jobs with tailBits=true (L=127, IS-98 ratios):
%   - awgn_9600: 0:0.25:4.0 dB (17 pts, 3000 frames/pt)
%   - awgn_4800: [1.5 2.0 2.25 2.5 2.75 3.0 3.25 3.5] dB (8 pts, 3000 frames/pt)
%   - awgn_2400: [1.5 2.0 2.25 2.5 2.75 3.0 3.25 3.5] dB (8 pts, 3000 frames/pt)
jobs = struct('id', {}, 'curve', {}, 'trafficRate', {}, 'EbNoDb', {}, ...
    'measureFrames', {}, 'blockSec', {}, 'seed', {}, 'overrides', {});
idx = 0;

awgnSnrs = 0:0.25:4.0;
for k = 1:numel(awgnSnrs)
    idx = idx + 1;
    sd = 20269100 + k * 17;
    jobs(idx) = make_job(idx, 'awgn_9600', 9600, awgnSnrs(k), 3000, 1.0, sd);
end

rateSnrs = [1.5, 2.0, 2.25, 2.5, 2.75, 3.0, 3.25, 3.5];
for rate = [4800, 2400]
    for k = 1:numel(rateSnrs)
        idx = idx + 1;
        mIdx = find(abs(awgnSnrs - rateSnrs(k)) < 1e-9, 1);
        sd = 20269100 + mIdx * 17;
        jobs(idx) = make_job(idx, sprintf('awgn_%d', rate), rate, rateSnrs(k), 3000, 1.0, sd);
    end
end
end

function j = make_job(id, curve, rate, snr, nFrames, bSec, seed)
ov = struct('channelMode', 'awgn', 'pathDelays', 2, 'pathPowers', 1, ...
    'maxFingers', 1, 'trafficRate', rate, 'tailBits', true, 'EbNoDb', snr, ...
    'pilotFilterMode', 'ma_sym', 'pilotFilterLen', 127, ...
    'startupFrames', 5, 'measureFrames', nFrames, 'seed', seed, ...
    'runGenie', true, 'runFrozenH', false, 'runNormMrc', false);
j = struct('id', id, 'curve', curve, 'trafficRate', rate, 'EbNoDb', snr, ...
    'measureFrames', nFrames, 'blockSec', bSec, 'seed', seed, 'overrides', ov);
end
