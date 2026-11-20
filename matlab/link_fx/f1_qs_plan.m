function jobs = f1_qs_plan()
% Return sharded F1 quasi-static [2,7] 1:0.36 paired jobs (210 strat calls/pt, 7 shards/pt):
%   - qs_9600: EbNo [10, 14, 15, 16] dB (around BER 1e-2 and 1e-3, p4_qs_plan seeds)
%   - qs_4800: EbNo 15 dB (paired hCalls with qs_9600 @ 15 dB)
%   - qs_2400: EbNo 15 dB (paired hCalls with qs_9600 @ 15 dB)
% qs_9600 @ 15 dB also runs the fixed Viterbi traceback-depth sweep.
jobs = struct('id', {}, 'curve', {}, 'trafficRate', {}, 'EbNoDb', {}, ...
    'shardIdx', {}, 'nShards', {}, 'callRange', {}, ...
    'planSeed', {}, 'callSeedBase', {}, 'gammaEdgesDb', {}, 'nPerStratum', {}, ...
    'runDepthSweep', {});

gammaEdges = [-6, -2, 0, 1.5, 3, 5, 8];
nPerStrat  = [20, 25, 30, 35, 35, 30, 20, 15]; % 210 calls = 7 shards x 30 calls

% Match exact si indices from p4_qs_plan ([4 6 8 10 12 13 14 15 16 17 18]).
snrs = [10, 14, 15, 16];
siMap = [4, 7, 8, 9];
pBase = 20271000;
cBase = 20275000;

idx = 0;
for k = 1:numel(snrs)
    snr = snrs(k);
    si = siMap(k);
    pSeed = pBase + si * 13;
    cSeed = cBase + si * 500;
    doSweep = (snr == 15);
    for sh = 1:7
        idx = idx + 1;
        jobs(idx) = struct('id', idx, 'curve', 'qs_9600', 'trafficRate', 9600, 'EbNoDb', snr, ...
            'shardIdx', sh, 'nShards', 7, 'callRange', [(sh-1)*30 + 1, sh*30], ...
            'planSeed', pSeed, 'callSeedBase', cSeed, ...
            'gammaEdgesDb', gammaEdges, 'nPerStratum', nPerStrat, 'runDepthSweep', doSweep);
    end
end

% Rate adaptation points at 15 dB (paired with qs_9600 @ 15 dB, si=8).
pSeed15 = pBase + 8 * 13;
cSeed15 = cBase + 8 * 500;
for rate = [4800, 2400]
    for sh = 1:7
        idx = idx + 1;
        jobs(idx) = struct('id', idx, 'curve', sprintf('qs_%d', rate), 'trafficRate', rate, 'EbNoDb', 15, ...
            'shardIdx', sh, 'nShards', 7, 'callRange', [(sh-1)*30 + 1, sh*30], ...
            'planSeed', pSeed15, 'callSeedBase', cSeed15, ...
            'gammaEdgesDb', gammaEdges, 'nPerStratum', nPerStrat, 'runDepthSweep', false);
    end
end
end
