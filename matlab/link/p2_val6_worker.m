function p2_val6_worker(jobId, outDir)
% Tighter estimator validation at 6 dB ([2,7], 1:0.36, L=127, 5+25 frames/call):
%   jobId 1..10: 600 plain MC calls (60 calls/shard)
%   jobId 11..17: 210 stratified calls (30 calls/shard)
if nargin < 2 || isempty(outDir)
    outDir = fullfile(pwd, 'results', 'link-power', 'P2', 'val6_jobs');
end
if ~exist(outDir, 'dir'), mkdir(outDir); end

EbNoDb = 6.0;
pathPowers = [1; 0.36];
gammaEdges = [-6, -2, 0, 1.5, 3, 5, 8];
nPerStrat  = [20, 25, 30, 35, 35, 30, 20, 15];

if jobId <= 10 || jobId >= 18
    mode = 'mc';
    if jobId <= 10
        sh = jobId;
    else
        sh = jobId - 7; % jobId 18..27 -> shards 11..20 (calls 601..1200)
    end
    cIdx = (sh - 1)*60 + (1:60);
    sPlan = [];
    stratShard = ones(numel(cIdx), 1);
    callSeedBase = 20268100;
else
    mode = 'strat';
    sh = jobId - 10;
    cIdx = (sh - 1)*30 + (1:30);
    sPlan = qs_strat_sample(pathPowers, EbNoDb, gammaEdges, nPerStrat, 20268200);
    hShard = sPlan.hCalls(cIdx, :);
    stratShard = sPlan.stratumIdx(cIdx);
    callSeedBase = 20268500;
end

nCalls = numel(cIdx);
trackBer = zeros(nCalls, 1); trackFer = zeros(nCalls, 1);
genieBer = zeros(nCalls, 1); genieFer = zeros(nCalls, 1);
callSec = zeros(nCalls, 1);

t0 = tic;
for k = 1:nCalls
    ov = struct('channelMode', 'quasi_static', 'pathDelays', [2; 7], 'pathPowers', pathPowers, ...
        'EbNoDb', EbNoDb, 'pilotFilterMode', 'ma_sym', 'pilotFilterLen', 127, ...
        'startupFrames', 5, 'measureFrames', 25, ...
        'seed', callSeedBase + cIdx(k), 'runGenie', true, 'runFrozenH', false, 'runNormMrc', false);
    if strcmp(mode, 'strat')
        ov.staticH = hShard(k, :);
    end
    out = link_run(link_config(ov));
    trackBer(k) = out.trackBer; trackFer(k) = out.trackFer;
    genieBer(k) = out.genieBer; genieFer(k) = out.genieFer;
    callSec(k) = out.elapsedSeconds;
end

res = struct('jobId', jobId, 'mode', mode, 'stratumIdx', stratShard(:), ...
    'trackBer', trackBer, 'trackFer', trackFer, 'genieBer', genieBer, 'genieFer', genieFer, ...
    'callSec', callSec, 'elapsedSeconds', toc(t0));
if strcmp(mode, 'strat')
    res.weights = sPlan.weights;
else
    res.weights = 1.0;
end
save(fullfile(outDir, sprintf('job_%02d.mat', jobId)), 'res');
fprintf('[P2-VAL6 %02d/17] %-5s calls=%d (%.1fs)\n', jobId, mode, nCalls, res.elapsedSeconds);
end
