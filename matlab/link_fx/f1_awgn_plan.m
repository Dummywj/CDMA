function jobs = f1_awgn_plan()
% Return F1 AWGN paired comparison jobs (legacyFloat vs hwFloat vs wideFixed):
%   - Jobs 1..15: awgn_9600, 0:0.25:3.5 dB (15 pts, 3000 frames/pt, p4_awgn_plan seeds)
%   - Job 16:     awgn_4800, 2.5 dB (3000 frames, paired seed)
%   - Job 17:     awgn_2400, 2.5 dB (3000 frames, paired seed)
% Job 11 (awgn_9600 @ 2.5 dB) also runs the fixed Viterbi traceback-depth sweep.
jobs = struct('id', {}, 'curve', {}, 'trafficRate', {}, 'EbNoDb', {}, ...
    'measureFrames', {}, 'seed', {}, 'runDepthSweep', {}, 'overrides', {});

snrs = 0:0.25:3.5;
idx = 0;
for k = 1:numel(snrs)
    idx = idx + 1;
    sd = 20269100 + k * 17;
    doSweep = (abs(snrs(k) - 2.5) < 1e-9);
    jobs(idx) = make_job(idx, 'awgn_9600', 9600, snrs(k), 3000, sd, doSweep);
end

mIdx25 = find(abs(snrs - 2.5) < 1e-9, 1);
sd25 = 20269100 + mIdx25 * 17;
for rate = [4800, 2400]
    idx = idx + 1;
    jobs(idx) = make_job(idx, sprintf('awgn_%d', rate), rate, 2.5, 3000, sd25, false);
end
end

function j = make_job(id, curve, rate, snr, nFrames, seed, doSweep)
ov = struct('channelMode', 'awgn', 'pathDelays', 2, 'pathPowers', 1, ...
    'maxFingers', 1, 'trafficRate', rate, 'tailBits', true, 'EbNoDb', snr, ...
    'pilotFilterMode', 'ma_sym', 'pilotFilterLen', 127, ...
    'startupFrames', 5, 'measureFrames', nFrames, 'seed', seed, ...
    'runGenie', false);
j = struct('id', id, 'curve', curve, 'trafficRate', rate, 'EbNoDb', snr, ...
    'measureFrames', nFrames, 'seed', seed, 'runDepthSweep', doSweep, 'overrides', ov);
end
