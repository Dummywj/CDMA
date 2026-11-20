function p1_awgn_worker(jobId, outDir)
% Execute a single P1 AWGN verification or candidate-L job and save compact results.
if nargin < 2 || isempty(outDir)
    outDir = fullfile(pwd, 'results', 'link-power', 'P1', 'awgn_jobs');
end
if ~exist(outDir, 'dir'), mkdir(outDir); end

jobs = p1_awgn_plan();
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
res.reassignmentCount = out.reassignmentCount;
res.elapsedSeconds = out.elapsedSeconds;
res.trackFrameErrors = uint16(out.trackFrameErrors);
res.genieFrameErrors = uint16(out.genieFrameErrors);

saveFile = fullfile(outDir, sprintf('job_%03d.mat', jobId));
save(saveFile, 'res');
fprintf('[P1-AWGN %02d/%02d] %-9s %-10s snr=%4.2f genie=%.4e track=%.4e lock=%.3f (%.1fs)\n', ...
    jobId, numel(jobs), job.group, job.label, job.EbNoDb, ...
    genieStats.ber, trackStats.ber, out.fingerExactFrac, out.elapsedSeconds);
end
