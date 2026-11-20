function p2_qs_worker(jobId, outDir)
% Execute one sharded P2+P3 quasi-static Rayleigh job and save per-call BER/FER
% and P3 finger-tracking diagnostics with host provenance.
if nargin < 2 || isempty(outDir)
    outDir = fullfile(pwd, 'results', 'link-power', 'P2', 'qs_jobs');
end
if ~exist(outDir, 'dir'), mkdir(outDir); end

jobs = p2_qs_plan();
assert(jobId >= 1 && jobId <= numel(jobs), 'Invalid jobId %d', jobId);
job = jobs(jobId);

cIdx = job.callRange(1) : job.callRange(2);
nCalls = numel(cIdx);
sPlan = qs_strat_sample(job.pathPowers, job.EbNoDb, job.gammaEdgesDb, job.nPerStratum, job.planSeed);
hShard = sPlan.hCalls(cIdx, :);
stratShard = sPlan.stratumIdx(cIdx);

trackBer = zeros(nCalls, 1); trackFer = zeros(nCalls, 1);
genieBer = zeros(nCalls, 1); genieFer = zeros(nCalls, 1);
normMrcBer = nan(nCalls, 1); normMrcFer = nan(nCalls, 1);
exactLock = zeros(nCalls, 1); within1Lock = zeros(nCalls, 1);
meanActive = zeros(nCalls, 1); reassCount = zeros(nCalls, 1);
bothFoundAny = false(nCalls, 1); bothFoundMeas = false(nCalls, 1);
firstLockP1 = nan(nCalls, 1); firstLockP2 = nan(nCalls, 1);
adjToggleCount = zeros(nCalls, 1);
callSec = zeros(nCalls, 1);

startupF = 5; measF = 25;
trueDelays = round(job.pathDelays(:) * 4); % 4x OSR samples

t0 = tic;
for k = 1:nCalls
    cid = cIdx(k);
    ov = struct('channelMode', 'quasi_static', 'pathDelays', job.pathDelays, ...
        'pathPowers', job.pathPowers, 'staticH', hShard(k, :), ...
        'trafficRate', job.trafficRate, 'EbNoDb', job.EbNoDb, ...
        'pilotFilterMode', 'ma_sym', 'pilotFilterLen', 127, ...
        'startupFrames', startupF, 'measureFrames', measF, ...
        'seed', job.callSeedBase + cid, 'runGenie', true, ...
        'runFrozenH', false, 'runNormMrc', job.runNormMrc);
    out = link_run(link_config(ov));

    trackBer(k) = out.trackBer; trackFer(k) = out.trackFer;
    genieBer(k) = out.genieBer; genieFer(k) = out.genieFer;
    if job.runNormMrc
        normMrcBer(k) = out.normMrcBer;
        normMrcFer(k) = out.normMrcFer;
    end
    exactLock(k) = out.fingerExactFrac;
    within1Lock(k) = out.fingerWithin1Frac;
    meanActive(k) = out.fingerMeanActive;
    reassCount(k) = out.reassignmentCount;
    callSec(k) = out.elapsedSeconds;

    % P3 per-call finger diagnostics
    dTr = out.fingerDelaysTrace; % (startupF+measF) x 2
    aTr = out.fingerActiveTrace; % logical
    nTot = size(dTr, 1);
    p1Locked = false(nTot, 1);
    p2Locked = false(nTot, 1);
    for fr = 1:nTot
        actD = dTr(fr, aTr(fr, :));
        if any(abs(actD - trueDelays(1)) <= 1), p1Locked(fr) = true; end
        if any(abs(actD - trueDelays(2)) <= 1), p2Locked(fr) = true; end
    end
    f1 = find(p1Locked, 1, 'first');
    f2 = find(p2Locked, 1, 'first');
    if ~isempty(f1), firstLockP1(k) = f1; end
    if ~isempty(f2), firstLockP2(k) = f2; end
    bothFoundAny(k) = ~isempty(f1) && ~isempty(f2);
    bothFoundMeas(k) = any(p1Locked(startupF+1:end) & p2Locked(startupF+1:end));

    % Count adjacent 1/4-chip (+/-1 sample) toggles during measured frames
    toggles = 0;
    for fr = (startupF + 2) : nTot
        for f = 1:size(dTr, 2)
            if aTr(fr, f) && aTr(fr - 1, f) && abs(dTr(fr, f) - dTr(fr - 1, f)) == 1
                toggles = toggles + 1;
            end
        end
    end
    adjToggleCount(k) = toggles;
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
res.normMrcBer = normMrcBer; res.normMrcFer = normMrcFer;
res.exactLock = exactLock; res.within1Lock = within1Lock;
res.meanActive = meanActive; res.reassCount = reassCount;
res.bothFoundAny = bothFoundAny; res.bothFoundMeas = bothFoundMeas;
res.firstLockP1 = firstLockP1; res.firstLockP2 = firstLockP2;
res.adjToggleCount = adjToggleCount;
res.callSec = callSec; res.elapsedSeconds = elapsed;

save(fullfile(outDir, sprintf('job_%03d.mat', jobId)), 'res');
fprintf('[P2-QS %03d/%03d] %-9s snr=%2d sh=%d/7 host=%s (%.1fs)\n', ...
    jobId, numel(jobs), job.curve, job.EbNoDb, job.shardIdx, res.host, elapsed);
end
