function jobs = p1_qs_plan()
% Return sharded P1 quasi-static Rayleigh jobs:
%   1) mc_12: 600 plain MC calls at 12 dB (10 shards x 60 calls)
%   2) strat_12: 210 stratified calls at 12 dB (7 shards x 30 calls)
%   3) qs_filter: ma_sym L in {61, 127, 255, 383, 767} at 18 dB (paired 210 strat calls, 7 shards each)
%   4) qs_slope: 17 dB and 19 dB with L=255 (210 strat calls each, 7 shards each)
jobs = struct('id', {}, 'group', {}, 'label', {}, 'mode', {}, 'EbNoDb', {}, ...
    'pilotFilterLen', {}, 'shardIdx', {}, 'nShards', {}, 'callRange', {}, ...
    'planSeed', {}, 'callSeedBase', {}, 'measureFrames', {}, 'startupFrames', {}, ...
    'gammaEdgesDb', {}, 'nPerStratum', {});

gammaEdges = [-6, -2, 0, 1.5, 3, 5, 8];
nPerStrat  = [20, 25, 30, 35, 35, 30, 20, 15]; % 210 calls
idx = 0;

% 1) Plain MC at 12 dB (600 calls, 10 shards of 60)
for sh = 1:10
    idx = idx + 1;
    jobs(idx) = make_qs_job(idx, 'val_mc', 'mc_12dB', 'mc', 12.0, 127, sh, 10, ...
        [(sh-1)*60 + 1, sh*60], 20266100, 20267000, 25, 5, [], 600);
end

% 2) Stratified at 12 dB (210 calls, 7 shards of 30)
for sh = 1:7
    idx = idx + 1;
    jobs(idx) = make_qs_job(idx, 'val_strat', 'strat_12dB', 'strat', 12.0, 127, sh, 7, ...
        [(sh-1)*30 + 1, sh*30], 20266200, 20268000, 25, 5, gammaEdges, nPerStrat);
end

% 3) Pilot filter sweep at 18 dB (paired hCalls and call seeds across all L)
maLens = [61, 127, 255, 383, 767];
for li = 1:numel(maLens)
    L = maLens(li);
    for sh = 1:7
        idx = idx + 1;
        jobs(idx) = make_qs_job(idx, 'qs_filter', sprintf('ma_sym_%d', L), 'strat', 18.0, L, sh, 7, ...
            [(sh-1)*30 + 1, sh*30], 20266300, 20269000, 25, 5, gammaEdges, nPerStrat);
    end
end

% 4) Local slope / crossing points at 17 dB and 19 dB (L=255)
slopeSnrs = [17.0, 19.0];
for si = 1:numel(slopeSnrs)
    snr = slopeSnrs(si);
    for sh = 1:7
        idx = idx + 1;
        jobs(idx) = make_qs_job(idx, 'qs_slope', sprintf('snr_%.0fdB', snr), 'strat', snr, 255, sh, 7, ...
            [(sh-1)*30 + 1, sh*30], 20266400 + si*10, 20270000 + si*1000, 25, 5, gammaEdges, nPerStrat);
    end
end
end

function j = make_qs_job(id, group, label, mode, EbNoDb, L, sh, nSh, cRange, pSeed, cSeed, nMeas, nStart, gEdges, nPerS)
j = struct('id', id, 'group', group, 'label', label, 'mode', mode, 'EbNoDb', EbNoDb, ...
    'pilotFilterLen', L, 'shardIdx', sh, 'nShards', nSh, 'callRange', cRange, ...
    'planSeed', pSeed, 'callSeedBase', cSeed, 'measureFrames', nMeas, 'startupFrames', nStart, ...
    'gammaEdgesDb', gEdges, 'nPerStratum', nPerS);
end
