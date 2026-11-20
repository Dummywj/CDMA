function jobs = p2_qs_plan()
% Return sharded P2+P3 quasi-static two-path Rayleigh jobs (L=127, 210 strat calls/pt, 7 shards/pt):
%   1) qs_2_7:    [2,7],   1:0.36, 9600 bps, EbNo [4 6 8 10 12 13 14 15 16 17 18] (normMrc on 8,12,15)
%   2) qs_2_75:   [2,7.5], 1:0.36, 9600 bps, EbNo [4 6 8 10 12 13 14 15 16 17 18]
%   3) qs_eq_2_7: [2,7],   0.5:0.5,9600 bps, EbNo [4 6 8 10 12 13 14 15 16 17]
%   4) qs_4800:   [2,7],   1:0.36, 4800 bps, EbNo 15 (paired hCalls with qs_2_7 @ 15 dB)
%   5) qs_2400:   [2,7],   1:0.36, 2400 bps, EbNo 15 (paired hCalls with qs_2_7 @ 15 dB)
jobs = struct('id', {}, 'curve', {}, 'geomLabel', {}, 'powerLabel', {}, ...
    'pathDelays', {}, 'pathPowers', {}, 'trafficRate', {}, 'EbNoDb', {}, ...
    'runNormMrc', {}, 'shardIdx', {}, 'nShards', {}, 'callRange', {}, ...
    'planSeed', {}, 'callSeedBase', {}, 'gammaEdgesDb', {}, 'nPerStratum', {});

gammaEdges = [-6, -2, 0, 1.5, 3, 5, 8];
nPerStrat  = [20, 25, 30, 35, 35, 30, 20, 15]; % 210 calls = 7 shards x 30 calls
idx = 0;

curves = {
    'qs_2_7',    '[2,7]',   [2; 7],   '1:0.36',  [1; 0.36], 9600, [4 6 8 10 12 13 14 15 16 17 18], [8 12 15], 20271000, 20275000;
    'qs_2_75',   '[2,7.5]', [2; 7.5], '1:0.36',  [1; 0.36], 9600, [4 6 8 10 12 13 14 15 16 17 18], [],        20272000, 20276000;
    'qs_eq_2_7', '[2,7]',   [2; 7],   '0.5:0.5', [0.5; 0.5],9600, [4 6 8 10 12 13 14 15 16 17],    [],        20273000, 20277000;
};

for c = 1:size(curves, 1)
    cName = curves{c, 1}; gLbl = curves{c, 2}; dly = curves{c, 3};
    pLbl  = curves{c, 4}; pwr  = curves{c, 5}; rate = curves{c, 6};
    snrs  = curves{c, 7}; normSnrs = curves{c, 8};
    pBase = curves{c, 9}; cBase = curves{c, 10};
    for si = 1:numel(snrs)
        snr = snrs(si);
        doNorm = ismember(snr, normSnrs);
        pSeed = pBase + si * 13;
        cSeed = cBase + si * 500;
        for sh = 1:7
            idx = idx + 1;
            jobs(idx) = struct('id', idx, 'curve', cName, 'geomLabel', gLbl, ...
                'powerLabel', pLbl, 'pathDelays', dly, 'pathPowers', pwr, ...
                'trafficRate', rate, 'EbNoDb', snr, 'runNormMrc', doNorm, ...
                'shardIdx', sh, 'nShards', 7, 'callRange', [(sh-1)*30 + 1, sh*30], ...
                'planSeed', pSeed, 'callSeedBase', cSeed, ...
                'gammaEdgesDb', gammaEdges, 'nPerStratum', nPerStrat);
        end
    end
end

% Rate adaptation QS points at 15 dB (paired planSeed & callSeedBase with qs_2_7 @ 15 dB, si=8)
pSeed15 = 20271000 + 8 * 13;
cSeed15 = 20275000 + 8 * 500;
for rate = [4800, 2400]
    for sh = 1:7
        idx = idx + 1;
        jobs(idx) = struct('id', idx, 'curve', sprintf('qs_%d', rate), 'geomLabel', '[2,7]', ...
            'powerLabel', '1:0.36', 'pathDelays', [2; 7], 'pathPowers', [1; 0.36], ...
            'trafficRate', rate, 'EbNoDb', 15, 'runNormMrc', false, ...
            'shardIdx', sh, 'nShards', 7, 'callRange', [(sh-1)*30 + 1, sh*30], ...
            'planSeed', pSeed15, 'callSeedBase', cSeed15, ...
            'gammaEdgesDb', gammaEdges, 'nPerStratum', nPerStrat);
    end
end
end
