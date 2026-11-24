function cf_ber_worker(schedulePath, outDir)
% Paired BER shards (N3/N5 seed + sampling conventions, same as
% matlab/link_verify/verify_worker.m) but with explicit width-table paths.
% Each job: id, table ('float' or path to width JSON), rate, delay, ebno, shards.
root = fileparts(fileparts(fileparts(fileparts(fileparts(mfilename('fullpath'))))));
addpath(fullfile(root, 'matlab', 'link_fx'), fullfile(root, 'matlab', 'link_noise'), ...
    fullfile(root, 'matlab', 'link'));
addpath(fullfile(root, 'results', 'link-verify', 'fast'));
jobs = jsondecode(fileread(schedulePath));
if isstruct(jobs), jobs = num2cell(jobs); end
[~, host] = system('hostname');
host = strtrim(host);
for j = 1:numel(jobs)
    job = jobs{j};
    for shard = job.shards(:).'
        dirName = fullfile(outDir, 'shards', job.id);
        dest = fullfile(dirName, sprintf('%05d.json', shard));
        if isfile(dest), continue; end
        if ~isfolder(dirName), mkdir(dirName); end
        started = tic;
        fixed = ~strcmp(job.table, 'float');
        ov = struct('trafficRate', job.rate, 'startupFrames', 5, ...
            'allFixed', fixed, 'hwFriendly', true, 'runGenie', false, ...
            'EbNoDb', job.ebno, 'recordSoftAll', false);
        simulate = @link_fx_run;
        if fixed
            simulate = @n3_fast_run;
            tbl = job.table;
            if ~startsWith(tbl, '/'), tbl = fullfile(root, tbl); end
            assert(isfile(tbl), 'Missing width table %s', tbl);
            ov.widthTable = tbl;
        end
        if job.delay == 0
            ov.channelMode = 'awgn';
            ov.measureFrames = 200;
            ov.seed = 70300000 + 1000 * shard;
            sim = run_call(ov, simulate);
            data = struct('errors', sim.trackFrameErrors(:), ...
                'bits', repmat(sim.measuredBits / ov.measureFrames, ov.measureFrames, 1));
        else
            ov.channelMode = 'quasi_static';
            ov.pathPowers = [1; 0.36];
            ov.pathDelays = [2; job.delay];
            ov.measureFrames = 12;
            plan = qs_strat_sample(ov.pathPowers, ov.EbNoDb, ...
                [-6, -2, 0, 1.5, 3, 5, 8], [2, 3, 4, 6, 7, 5, 4, 3], 71300000 + shard);
            data = struct('errors', zeros(plan.totalCalls, 1), 'bits', zeros(plan.totalCalls, 1), ...
                'stratum', plan.stratumIdx(:), 'weights', plan.weights);
            for call = 1:plan.totalCalls
                ov.staticH = plan.hCalls(call, :).';
                ov.seed = 72300000 + 1000 * shard + call;
                sim = run_call(ov, simulate);
                data.errors(call) = sim.trackErrors;
                data.bits(call) = sim.measuredBits;
            end
        end
        data.host = host;
        data.elapsed = toc(started);
        fid = fopen([dest '.tmp'], 'w');
        assert(fid >= 0, 'Cannot open %s', dest);
        fprintf(fid, '%s\n', jsonencode(data));
        fclose(fid);
        movefile([dest '.tmp'], dest, 'f');
        fprintf('%s %05d %s errors=%d %.1f s\n', job.id, shard, host, sum(data.errors), toc(started));
    end
end
end

function sim = run_call(overrides, simulate)
cfg = link_fx_config(overrides);
fx_log_reset();
sim = simulate(cfg);
end
