function l2_2_worker(jobId, outDir)
% Execute a single L2.2 BER/FER curve job and save compact results to outDir.
if nargin < 2 || isempty(outDir)
    outDir = fullfile(pwd, 'results', 'link-realism', 'L2', 'l2_2_jobs');
end
if ~exist(outDir, 'dir'), mkdir(outDir); end

jobs = l2_2_plan();
assert(jobId >= 1 && jobId <= numel(jobs), 'Invalid jobId %d', jobId);
job = jobs(jobId);

cfg = link_config(job.overrides);
out = link_run(cfg);

trackStats = link_stats(out.trackFrameErrors, cfg.payloadPerFrame, cfg.frameSeconds, job.blockSec, 2000, job.seed + 1);
genieStats = link_stats(out.genieFrameErrors, cfg.payloadPerFrame, cfg.frameSeconds, job.blockSec, 2000, job.seed + 1);

res = struct();
res.job = job;
res.trackStats = trackStats;
res.genieStats = genieStats;
res.fingerExactFrac = out.fingerExactFrac;
res.fingerWithin1Frac = out.fingerWithin1Frac;
res.fingerMeanActive = out.fingerMeanActive;
res.reassignmentCount = out.reassignmentCount;
res.elapsedSeconds = out.elapsedSeconds;
res.secPerSimSec = out.secPerSimSec;
res.trackFrameErrors = uint16(out.trackFrameErrors);
res.genieFrameErrors = uint16(out.genieFrameErrors);

saveFile = fullfile(outDir, sprintf('job_%03d.mat', jobId));
save(saveFile, 'res');
fprintf('[L2.2 %02d/%02d] %-13s snr=%5.2f genie=%.4e (FER=%.3e) track=%.4e (FER=%.3e) exact=%.3f (%.1fs)\n', ...
    jobId, numel(jobs), job.curve, job.EbNoDb, genieStats.ber, genieStats.fer, ...
    trackStats.ber, trackStats.fer, out.fingerExactFrac, out.elapsedSeconds);
end
