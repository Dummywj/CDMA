function l2_3_worker(jobId, outDir)
% Execute a single L2.3 ablation job and save compact results.
if nargin < 2 || isempty(outDir)
    outDir = fullfile(pwd, 'results', 'link-realism', 'L2', 'l2_3_jobs');
end
if ~exist(outDir, 'dir'), mkdir(outDir); end

jobs = l2_3_plan();
assert(jobId >= 1 && jobId <= numel(jobs), 'Invalid jobId %d', jobId);
job = jobs(jobId);

cfg = link_config(job.overrides);
out = link_run(cfg);

res = struct();
res.job = job;
res.trackStats = link_stats(out.trackFrameErrors, cfg.payloadPerFrame, cfg.frameSeconds, job.blockSec, 2000, job.seed + 1);
res.genieStats = link_stats(out.genieFrameErrors, cfg.payloadPerFrame, cfg.frameSeconds, job.blockSec, 2000, job.seed + 1);
if cfg.runNormMrc
    res.normMrcStats = link_stats(out.normMrcFrameErrors, cfg.payloadPerFrame, cfg.frameSeconds, job.blockSec, 2000, job.seed + 1);
end
if cfg.runFrozenH
    res.frozenStats = link_stats(out.frozenFrameErrors, cfg.payloadPerFrame, cfg.frameSeconds, job.blockSec, 2000, job.seed + 1);
end

% Record startup finger lock state (first measured frame = startupFrames + 1)
f0 = cfg.startupFrames + 1;
res.startupActive = out.fingerActiveTrace(f0, :);
res.startupDelays = out.fingerDelaysTrace(f0, :);
res.fingerExactFrac = out.fingerExactFrac;
res.fingerWithin1Frac = out.fingerWithin1Frac;
res.fingerMeanActive = out.fingerMeanActive;
res.reassignmentCount = out.reassignmentCount;
res.elapsedSeconds = out.elapsedSeconds;

saveFile = fullfile(outDir, sprintf('job_%03d.mat', jobId));
save(saveFile, 'res');
fprintf('[L2.3 %02d/%02d] %-8s %-14s genie=%.3e track=%.3e exact=%.3f startAct=%d reass=%d (%.1fs)\n', ...
    jobId, numel(jobs), job.group, job.label, res.genieStats.ber, res.trackStats.ber, ...
    out.fingerExactFrac, sum(res.startupActive), out.reassignmentCount, out.elapsedSeconds);
end
