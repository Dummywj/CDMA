function f1_awgn_worker(jobId, outDir)
% Run one paired F1 AWGN job: legacyFloat (a9c75c0), hwFloat, and wideFixed.
% On awgn_9600 @ 2.5 dB, also runs the fixed Viterbi traceback-depth sweep.
if nargin < 2 || isempty(outDir)
    outDir = fullfile(pwd, 'results', 'link-fx', 'awgn');
end
if ~exist(outDir, 'dir'), mkdir(outDir); end

fxDir = fileparts(mfilename('fullpath'));
addpath(fxDir, fullfile(fxDir, '..', 'link'), fullfile(fxDir, '..', 'syncrake'), fullfile(fxDir, '..', 'fixed'));

jobs = f1_awgn_plan();
job = jobs(jobId);
outFile = fullfile(outDir, sprintf('job_%02d_%s_%.2fdB.mat', job.id, job.curve, job.EbNoDb));
if exist(outFile, 'file')
    fprintf('Skip existing %s\n', outFile);
    return
end

[~, host] = system('hostname');
host = strtrim(host);
t0 = tic;

% 1. Legacy float reference (a9c75c0 exact).
ovLeg = job.overrides; ovLeg.hwFriendly = false; ovLeg.allFixed = false;
outLeg = link_fx_run(link_fx_config(ovLeg));

% 2. Hardware-friendly float reference (Req 3).
ovHw = job.overrides; ovHw.hwFriendly = true; ovHw.allFixed = false;
outHw = link_fx_run(link_fx_config(ovHw));

% 3. Wide fixed baseline (s(38,22) + fixed terminated Viterbi).
ovFx = job.overrides; ovFx.hwFriendly = true; ovFx.allFixed = true;
ovFx.recordSoftAll = job.runDepthSweep;
cfgFx = link_fx_config(ovFx);
fx_log_reset();
outFx = link_fx_run(cfgFx);
repFx = fx_report();
totalOverflows = sum(repFx.Count);

% Optional fixed Viterbi traceback-depth sweep on exact same fixed soft values.
depthSweep = struct();
if job.runDepthSweep
    depths = [24, 32, 40, 48, 64, 96, 128, 192];
    nD = numel(depths);
    nPay = cfgFx.payloadPerFrame;
    nFrames = job.measureFrames;
    errMat = zeros(nFrames, nD);
    for di = 1:nD
        vCfg = struct('mode', 'fixed', 'q', cfgFx.vit.q, 'scale', cfgFx.vit.scale, ...
            'shift', cfgFx.vit.shift, 'input', 'soft', ...
            'normalization', cfgFx.vit.normalization, ...
            'metricWidth', cfgFx.vit.metricWidth, 'branchWidth', cfgFx.vit.branchWidth, ...
            'depth', depths(di), 'terminated', true);
        dec = vit_decode(outFx.softAllStore, vCfg);
        errMat(:, di) = sum(dec(1:nPay, :) ~= outFx.txBitsMeasStore, 1).';
    end
    depthSweep = struct('depths', depths, 'frameErrors', errMat);
end

res = struct();
res.job = job;
res.host = host;
res.payloadPerFrame = cfgFx.payloadPerFrame;
res.frameSeconds = cfgFx.frameSeconds;
res.legFrameErrors = outLeg.trackFrameErrors;
res.hwFrameErrors  = outHw.trackFrameErrors;
res.fxFrameErrors  = outFx.trackFrameErrors;
res.legBer = outLeg.trackBer;
res.hwBer  = outHw.trackBer;
res.fxBer  = outFx.trackBer;
res.fxOverflows = totalOverflows;
res.depthSweep = depthSweep;
res.elapsedSec = toc(t0);

save(outFile, 'res');
fprintf('[%s] Job %02d (%s %.2f dB): leg=%.4e hw=%.4e fx=%.4e ovf=%d (%.1f s)\n', ...
    host, job.id, job.curve, job.EbNoDb, res.legBer, res.hwBer, res.fxBer, totalOverflows, res.elapsedSec);
end
