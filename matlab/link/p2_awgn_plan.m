function jobs = p2_awgn_plan()
% Return P2 AWGN curve jobs (9600 full 0:0.25:4 dB + 4800/2400 rate adaptation around BER=1e-3).
jobs = struct('id', {}, 'curve', {}, 'trafficRate', {}, 'EbNoDb', {}, ...
    'measureFrames', {}, 'blockSec', {}, 'seed', {}, 'overrides', {});
idx = 0;

% 1) Full 9600 bit/s AWGN curve: 0:0.25:4.0 dB, 3000 frames (60 s, 576k bits)
awgnSnrs = 0:0.25:4.0;
for k = 1:numel(awgnSnrs)
    idx = idx + 1;
    sd = 20269100 + k * 17;
    jobs(idx) = make_job(idx, 'awgn_9600', 9600, awgnSnrs(k), 3000, 1.0, sd);
end

% 2) Rate adaptation: 4800 and 2400 bit/s around BER=1e-3 (paired seeds with 9600)
rateSnrs = [2.0, 2.75, 3.0, 3.25, 3.5];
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
    'maxFingers', 1, 'trafficRate', rate, 'EbNoDb', snr, ...
    'pilotFilterMode', 'ma_sym', 'pilotFilterLen', 127, ...
    'startupFrames', 5, 'measureFrames', nFrames, 'seed', seed, ...
    'runGenie', true, 'runFrozenH', false, 'runNormMrc', false);
j = struct('id', id, 'curve', curve, 'trafficRate', rate, 'EbNoDb', snr, ...
    'measureFrames', nFrames, 'blockSec', bSec, 'seed', seed, 'overrides', ov);
end
