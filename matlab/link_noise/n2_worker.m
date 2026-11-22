function n2_worker(jobIdxList)
%N2_WORKER Run one or more Phase N2 measurement jobs from results/link-noise/n2_manifest.json.
% Resumable: skips jobs whose output .mat already exists.
% Usage: n2_worker([1, 2, 3])

rootDir = fileparts(fileparts(fileparts(mfilename('fullpath'))));
addpath(fullfile(rootDir, 'matlab', 'link_noise'));
addpath(fullfile(rootDir, 'matlab', 'link_fx'));
addpath(fullfile(rootDir, 'matlab', 'link'));
addpath(fullfile(rootDir, 'matlab', 'syncrake'));
addpath(fullfile(rootDir, 'matlab', 'fixed'));

manifestPath = fullfile(rootDir, 'results', 'link-noise', 'n2_manifest.json');
manifest = jsondecode(fileread(manifestPath));
jobs = manifest.jobs;

outDir = fullfile(rootDir, 'results', 'link-noise', 'meas');
if ~exist(outDir, 'dir'), mkdir(outDir); end

[~, hostName] = system('hostname');
hostName = strtrim(hostName);

for k = 1:numel(jobIdxList)
    idx = jobIdxList(k);
    if idx < 1 || idx > numel(jobs), continue; end
    if iscell(jobs)
        job = jobs{idx};
    else
        job = jobs(idx);
    end
    outPath = fullfile(outDir, [job.id '.mat']);
    if exist(outPath, 'file')
        fprintf('[%s] Skip %d (%s): exists\n', hostName, idx, job.id);
        continue;
    end

    t0 = tic;
    tablePath = fullfile(rootDir, job.table_path);
    fx_log_reset();

    if strcmp(job.scenario, 'awgn_9600')
        chunkSize = 200;
        nChunks = round(job.size / chunkSize);
        frameErrors = zeros(job.size, 1);
        totalBits = 0;
        totalOv = 0;
        pos = 0;
        for c = 1:nChunks
            fx_log_reset();
            ov = struct( ...
                'channelMode', 'awgn', ...
                'EbNoDb', 2.50, ...
                'trafficRate', 9600, ...
                'startupFrames', 5, ...
                'measureFrames', chunkSize, ...
                'allFixed', true, ...
                'hwFriendly', true, ...
                'runGenie', false, ...
                'widthTable', tablePath, ...
                'seed', 20280000 + c * 100);
            cfg = link_fx_config(ov);
            res = link_fx_run(cfg);
            frameErrors(pos + 1 : pos + chunkSize) = res.trackFrameErrors;
            pos = pos + chunkSize;
            totalBits = totalBits + res.measuredBits;
            rep = fx_report();
            if ~isempty(rep) && isfield(rep, 'overflows')
                totalOv = totalOv + sum([rep.overflows]);
            end
        end
        out = struct();
        out.id = job.id;
        out.group = job.group;
        out.scenario = job.scenario;
        out.size = job.size;
        out.frameErrors = frameErrors;
        out.totalErrors = sum(frameErrors);
        out.totalBits = totalBits;
        out.ber = out.totalErrors / totalBits;
        out.overflows = totalOv;
        out.elapsedSec = toc(t0);
        out.host = hostName;
    else
        % Quasi-static [2, 7] or [2, 7.5] 1:0.36 at EbNoDb = 15.0 dB
        if strcmp(job.scenario, 'qs_2_7')
            pathDelays = [2; 7];
        else
            pathDelays = [2; 7.5];
        end
        gammaEdges = [-6, -2, 0, 1.5, 3, 5, 8];
        if job.size == 90
            nPerStrat = [6, 10, 14, 18, 18, 14, 8, 2];
            measFrames = 10;
            planSeed = 20279100;
            callSeedBase = 20281000;
        else
            nPerStrat = [8, 12, 16, 20, 20, 16, 12, 10];
            measFrames = 12;
            planSeed = 20279200;
            callSeedBase = 20282000;
        end
        plan = qs_strat_sample([1; 0.36], 15.0, gammaEdges, nPerStrat, planSeed);
        nCalls = plan.totalCalls;
        callErrors = zeros(nCalls, 1);
        callBits = zeros(nCalls, 1);
        callLock = zeros(nCalls, 1);
        totalOv = 0;
        for ci = 1:nCalls
            fx_log_reset();
            ov = struct( ...
                'channelMode', 'quasi_static', ...
                'pathDelays', pathDelays, ...
                'pathPowers', [1; 0.36], ...
                'staticH', plan.hCalls(ci, :).', ...
                'EbNoDb', 15.0, ...
                'trafficRate', 9600, ...
                'startupFrames', 5, ...
                'measureFrames', measFrames, ...
                'allFixed', true, ...
                'hwFriendly', true, ...
                'runGenie', false, ...
                'widthTable', tablePath, ...
                'seed', callSeedBase + ci);
            cfg = link_fx_config(ov);
            res = link_fx_run(cfg);
            callErrors(ci) = res.trackErrors;
            callBits(ci) = res.measuredBits;
            callLock(ci) = res.fingerExactFrac;
            rep = fx_report();
            if ~isempty(rep) && isfield(rep, 'overflows')
                totalOv = totalOv + sum([rep.overflows]);
            end
        end
        % Stratified BER
        stratBer = 0;
        for s = 1:numel(plan.weights)
            m = (plan.stratumIdx == s);
            if any(m)
                stratBer = stratBer + plan.weights(s) * mean(callErrors(m) ./ callBits(m));
            end
        end
        out = struct();
        out.id = job.id;
        out.group = job.group;
        out.scenario = job.scenario;
        out.size = job.size;
        out.callErrors = callErrors;
        out.callBits = callBits;
        out.stratumIdx = plan.stratumIdx;
        out.weights = plan.weights;
        out.nPerStratum = plan.nPerStratum;
        out.ber = stratBer;
        out.meanLockFrac = mean(callLock);
        out.overflows = totalOv;
        out.elapsedSec = toc(t0);
        out.host = hostName;
    end

    tmpPath = [outPath '.tmp.mat'];
    save(tmpPath, 'out');
    movefile(tmpPath, outPath);
    fprintf('[%s] Done %d/%d (%s): BER=%.4e, ov=%d, %.1fs\n', ...
        hostName, idx, numel(jobs), job.id, out.ber, out.overflows, out.elapsedSec);
end
end
