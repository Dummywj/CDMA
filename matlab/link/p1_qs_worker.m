function p1_qs_worker(jobId, outDir)
% Execute one sharded P1 quasi-static Rayleigh job and save per-call metrics.
if nargin < 2 || isempty(outDir)
    outDir = fullfile(pwd, 'results', 'link-power', 'P1', 'qs_jobs');
end
if ~exist(outDir, 'dir'), mkdir(outDir); end

jobs = p1_qs_plan();
assert(jobId >= 1 && jobId <= numel(jobs), 'Invalid jobId %d', jobId);
job = jobs(jobId);

cIdx = job.callRange(1) : job.callRange(2);
nCalls = numel(cIdx);
pathPowers = [1; 0.36];

if strcmp(job.mode, 'strat')
    sPlan = qs_strat_sample(pathPowers, job.EbNoDb, job.gammaEdgesDb, job.nPerStratum, job.planSeed);
    hShard = sPlan.hCalls(cIdx, :);
    stratShard = sPlan.stratumIdx(cIdx);
else
    sPlan = [];
    hShard = complex(nan(nCalls, 2));
    stratShard = ones(nCalls, 1);
end

trackBer = zeros(nCalls, 1);
trackFer = zeros(nCalls, 1);
genieBer = zeros(nCalls, 1);
genieFer = zeros(nCalls, 1);
exactLock = zeros(nCalls, 1);
within1Lock = zeros(nCalls, 1);
meanActive = zeros(nCalls, 1);
reassCount = zeros(nCalls, 1);
callSec = zeros(nCalls, 1);
hUsed = complex(zeros(nCalls, 2));

t0 = tic;
for k = 1:nCalls
    cid = cIdx(k);
    ov = struct('channelMode', 'quasi_static', 'pathDelays', [2; 7], 'pathPowers', pathPowers, ...
        'EbNoDb', job.EbNoDb, 'pilotFilterMode', 'ma_sym', 'pilotFilterLen', job.pilotFilterLen, ...
        'startupFrames', job.startupFrames, 'measureFrames', job.measureFrames, ...
        'seed', job.callSeedBase + cid, 'runGenie', true, 'runFrozenH', false, 'runNormMrc', false);
    if strcmp(job.mode, 'strat')
        ov.staticH = hShard(k, :);
    end
    cfg = link_config(ov);
    out = link_run(cfg);
    trackBer(k) = out.trackBer;
    trackFer(k) = out.trackFer;
    genieBer(k) = out.genieBer;
    genieFer(k) = out.genieFer;
    exactLock(k) = out.fingerExactFrac;
    within1Lock(k) = out.fingerWithin1Frac;
    meanActive(k) = out.fingerMeanActive;
    reassCount(k) = out.reassignmentCount;
    callSec(k) = out.elapsedSeconds;
    hUsed(k, :) = out.hInit;
end
elapsed = toc(t0);

res = struct();
res.job = job;
res.callIdx = cIdx(:);
res.stratumIdx = stratShard(:);
res.hUsed = hUsed;
res.trackBer = trackBer;
res.trackFer = trackFer;
res.genieBer = genieBer;
res.genieFer = genieFer;
res.exactLock = exactLock;
res.within1Lock = within1Lock;
res.meanActive = meanActive;
res.reassCount = reassCount;
res.callSec = callSec;
res.elapsedSeconds = elapsed;
if strcmp(job.mode, 'strat')
    res.weights = sPlan.weights;
    res.gammaEdgesDb = sPlan.gammaEdgesDb;
else
    res.weights = 1.0;
    res.gammaEdgesDb = [];
end

saveFile = fullfile(outDir, sprintf('job_%03d.mat', jobId));
save(saveFile, 'res');
fprintf('[P1-QS %02d/%02d] %-9s %-10s sh=%d/%d snr=%.1f L=%3d (%.1fs, %.2fs/call)\n', ...
    jobId, numel(jobs), job.group, job.label, job.shardIdx, job.nShards, ...
    job.EbNoDb, job.pilotFilterLen, elapsed, mean(callSec));
end
