function f1_qs_worker(jobId, outDir)
% Run one sharded F1 quasi-static [2,7] 1:0.36 job (30 calls/shard), paired across
% legacyFloat (a9c75c0), hwFloat (Req 3), and wideFixed (F1).
if nargin < 2 || isempty(outDir)
    outDir = fullfile(pwd, 'results', 'link-fx', 'qs');
end
if ~exist(outDir, 'dir'), mkdir(outDir); end

fxDir = fileparts(mfilename('fullpath'));
addpath(fxDir, fullfile(fxDir, '..', 'link'), fullfile(fxDir, '..', 'syncrake'), fullfile(fxDir, '..', 'fixed'));

jobs = f1_qs_plan();
job = jobs(jobId);
outFile = fullfile(outDir, sprintf('job_%02d_%s_%ddB_sh%d.mat', ...
    job.id, job.curve, job.EbNoDb, job.shardIdx));
if exist(outFile, 'file')
    fprintf('Skip existing %s\n', outFile);
    return
end

[~, host] = system('hostname');
host = strtrim(host);
t0 = tic;

plan = qs_strat_sample([1; 0.36], job.EbNoDb, job.gammaEdgesDb, job.nPerStratum, job.planSeed);
c1 = job.callRange(1); c2 = job.callRange(2);
nCalls = c2 - c1 + 1;

depths = [24, 32, 40, 48, 64, 96, 128, 192];
nD = numel(depths);

legBer = zeros(nCalls, 1); hwBer = zeros(nCalls, 1); fxBer = zeros(nCalls, 1);
legFer = zeros(nCalls, 1); hwFer = zeros(nCalls, 1); fxFer = zeros(nCalls, 1);
fxOverflows = zeros(nCalls, 1);
depthBer = zeros(nCalls, nD);
depthFer = zeros(nCalls, nD);
stratumIdx = plan.stratumIdx(c1:c2);

for k = 1:nCalls
    ci = c1 + k - 1;
    hCall = plan.hCalls(ci, :).';
    sd = job.callSeedBase + ci;
    ovBase = struct('channelMode', 'quasi_static', 'pathDelays', [2; 7], 'pathPowers', [1; 0.36], ...
        'staticH', hCall, 'maxFingers', 2, 'trafficRate', job.trafficRate, 'tailBits', true, ...
        'EbNoDb', job.EbNoDb, 'pilotFilterMode', 'ma_sym', 'pilotFilterLen', 127, ...
        'startupFrames', 5, 'measureFrames', 25, 'seed', sd, 'runGenie', false);

    ovLeg = ovBase; ovLeg.hwFriendly = false; ovLeg.allFixed = false;
    oLeg = link_fx_run(link_fx_config(ovLeg));

    ovHw = ovBase; ovHw.hwFriendly = true; ovHw.allFixed = false;
    oHw = link_fx_run(link_fx_config(ovHw));

    ovFx = ovBase; ovFx.hwFriendly = true; ovFx.allFixed = true;
    ovFx.recordSoftAll = job.runDepthSweep;
    cfgFx = link_fx_config(ovFx);
    fx_log_reset();
    oFx = link_fx_run(cfgFx);
    repFx = fx_report();

    legBer(k) = oLeg.trackBer; legFer(k) = oLeg.trackFer;
    hwBer(k)  = oHw.trackBer;  hwFer(k)  = oHw.trackFer;
    fxBer(k)  = oFx.trackBer;  fxFer(k)  = oFx.trackFer;
    fxOverflows(k) = sum(repFx.Count);

    if job.runDepthSweep
        nPay = cfgFx.payloadPerFrame;
        totalBits = nPay * size(oFx.txBitsMeasStore, 2);
        for di = 1:nD
            vCfg = struct('mode', 'fixed', 'q', cfgFx.vit.q, 'scale', cfgFx.vit.scale, ...
                'shift', cfgFx.vit.shift, 'input', 'soft', ...
                'normalization', cfgFx.vit.normalization, ...
                'metricWidth', cfgFx.vit.metricWidth, 'branchWidth', cfgFx.vit.branchWidth, ...
                'depth', depths(di), 'terminated', true);
            dec = vit_decode(oFx.softAllStore, vCfg);
            fe = sum(dec(1:nPay, :) ~= oFx.txBitsMeasStore, 1);
            depthBer(k, di) = sum(fe) / totalBits;
            depthFer(k, di) = mean(fe > 0);
        end
    end
end

res = struct();
res.job = job;
res.host = host;
res.stratumIdx = stratumIdx;
res.legBer = legBer; res.hwBer = hwBer; res.fxBer = fxBer;
res.legFer = legFer; res.hwFer = hwFer; res.fxFer = fxFer;
res.fxOverflows = fxOverflows;
if job.runDepthSweep
    res.depths = depths;
    res.depthBer = depthBer;
    res.depthFer = depthFer;
end
res.elapsedSec = toc(t0);

save(outFile, 'res');
fprintf('[%s] QS Job %02d (%s %ddB sh%d): ovf=%d (%.1f s)\n', ...
    host, job.id, job.curve, job.EbNoDb, job.shardIdx, sum(fxOverflows), res.elapsedSec);
end
