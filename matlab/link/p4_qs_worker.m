function p4_qs_worker(jobId, outDir)
% Execute one sharded P4 quasi-static Rayleigh job (tailBits=true) and save per-call BER/FER.
if nargin < 2 || isempty(outDir)
    outDir = fullfile(pwd, 'results', 'link-power', 'P4', 'qs_jobs');
end
if ~exist(outDir, 'dir'), mkdir(outDir); end

jobs = p4_qs_plan();
assert(jobId >= 1 && jobId <= numel(jobs), 'Invalid jobId %d', jobId);
job = jobs(jobId);

cIdx = job.callRange(1) : job.callRange(2);
nCalls = numel(cIdx);
sPlan = qs_strat_sample(job.pathPowers, job.EbNoDb, job.gammaEdgesDb, job.nPerStratum, job.planSeed);
hShard = sPlan.hCalls(cIdx, :);
stratShard = sPlan.stratumIdx(cIdx);

trackBer = zeros(nCalls, 1); trackFer = zeros(nCalls, 1);
genieBer = zeros(nCalls, 1); genieFer = zeros(nCalls, 1);
callSec = zeros(nCalls, 1);

startupF = 5; measF = 25;
t0 = tic;
for k = 1:nCalls
    cid = cIdx(k);
    ov = struct('channelMode', 'quasi_static', 'pathDelays', job.pathDelays, ...
        'pathPowers', job.pathPowers, 'staticH', hShard(k, :), ...
        'trafficRate', job.trafficRate, 'tailBits', true, 'EbNoDb', job.EbNoDb, ...
        'pilotFilterMode', 'ma_sym', 'pilotFilterLen', 127, ...
        'startupFrames', startupF, 'measureFrames', measF, ...
        'seed', job.callSeedBase + cid, 'runGenie', true, ...
        'runFrozenH', false, 'runNormMrc', false);
    out = link_run(link_config(ov));

    trackBer(k) = out.trackBer; trackFer(k) = out.trackFer;
    genieBer(k) = out.genieBer; genieFer(k) = out.genieFer;
    callSec(k) = out.elapsedSeconds;
end
elapsed = toc(t0);

[~, host] = system('hostname');
res = struct();
res.host = strtrim(host);
res.job = job;
res.callIdx = cIdx(:);
res.stratumIdx = stratShard(:);
res.weights = sPlan.weights;
res.hUsed = hShard;
res.trackBer = trackBer; res.trackFer = trackFer;
res.genieBer = genieBer; res.genieFer = genieFer;
res.callSec = callSec; res.elapsedSeconds = elapsed;

save(fullfile(outDir, sprintf('job_%03d.mat', jobId)), 'res');
fprintf('[P4-QS %03d/%03d] %-9s snr=%2d sh=%d/7 host=%s (%.1fs)\n', ...
    jobId, numel(jobs), job.curve, job.EbNoDb, job.shardIdx, res.host, elapsed);
end
