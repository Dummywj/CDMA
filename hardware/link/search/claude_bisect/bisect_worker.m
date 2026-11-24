function bisect_worker(batchName, useFast, outDir)
%BISECT_WORKER Run resumable paired simulation shards from a host-local schedule.
arguments
    batchName
    useFast (1, 1) logical = false
    outDir (1, :) char = ''
end
root = fileparts(fileparts(fileparts(fileparts(fileparts(mfilename('fullpath'))))));
addpath(fullfile(root, 'matlab', 'link_fx'));
if isempty(outDir), outDir = fullfile(root, 'results', 'link-noise', 'bisect'); end
phase = "bisect";  % disables recordSoftAll dumps
simulate = @link_fx_run;
if useFast
    addpath(fullfile(root, 'results', 'link-noise', 'n3', 'fast'));
    addpath(fullfile(root, 'matlab', 'link_noise'), '-end');
    simulate = @n3_fast_run;
end
manifest = jsondecode(fileread(fullfile(outDir, 'manifest.json')));
schedule = readmatrix(fullfile(outDir, 'schedule', [batchName '.csv']));
scenarios = {'awgn_9600', 'qs_2_7', 'qs_2_7p5'};
[~, host] = system('hostname');
host = strtrim(host);

for row = 1:size(schedule, 1)
    if iscell(manifest.jobs)
        job = manifest.jobs{schedule(row, 1)};
    else
        job = manifest.jobs(schedule(row, 1));
    end
    shard = schedule(row, 2);
    dest = fullfile(outDir, 'shards', job.id, sprintf('%05d.json', shard));
    if isfile(dest), continue; end
    scenario = find(strcmp(job.scenario, scenarios));
    started = tic;
    overrides = struct('trafficRate', 9600, 'startupFrames', 5, ...
        'allFixed', true, 'hwFriendly', true, 'runGenie', false, ...
        'EbNoDb', job.ebno_db, 'widthTable', fullfile(root, job.table_path));
    overrides.recordSoftAll = phase == "n3" && (strcmp(job.group, 'ref') && scenario <= 2 ...
        || shard == 1 && ~strcmp(job.group, 'curve'));
    if scenario == 1
        overrides.channelMode = 'awgn';
        overrides.measureFrames = manifest.shard_size.awgn_9600;
        overrides.seed = 70300000 + 1000 * shard;
        cfg = link_fx_config(overrides);
        fx_log_reset();
        sim = simulate(cfg);
        data = struct('errors', sim.trackFrameErrors(:), ...
            'bits', repmat(sim.measuredBits / cfg.measureFrames, cfg.measureFrames, 1));
        if overrides.recordSoftAll
            soft = sim.softAllStore;
            bits = sim.txBitsMeasStore;
        end
    else
        overrides.channelMode = 'quasi_static';
        overrides.pathDelays = [2; 7 + 0.5 * (scenario == 3)];
        overrides.pathPowers = [1; 0.36];
        overrides.measureFrames = 12;
        plan = make_qs_plan(overrides, manifest.qs_allocation, shard);
        data = struct('errors', zeros(plan.totalCalls, 1), 'bits', zeros(plan.totalCalls, 1), ...
            'stratum', plan.stratumIdx(:), 'weights', plan.weights, ...
            'active_fingers', zeros(plan.totalCalls, 1), ...
            'correct_fingers_fraction', zeros(plan.totalCalls, 1));
        for call = 1:plan.totalCalls
            overrides.staticH = plan.hCalls(call, :).';
            overrides.seed = 72300000 + 1000 * shard + call;
            cfg = link_fx_config(overrides);
            fx_log_reset();
            sim = simulate(cfg);
            data.errors(call) = sim.trackErrors;
            data.bits(call) = sim.measuredBits;
            data.active_fingers(call) = sim.fingerMeanActive;
            data.correct_fingers_fraction(call) = sim.fingerExactFrac;
            if overrides.recordSoftAll
                frames = (call - 1) * cfg.measureFrames + (1:cfg.measureFrames);
                soft(:, frames) = sim.softAllStore; %#ok<AGROW>
                bits(:, frames) = sim.txBitsMeasStore; %#ok<AGROW>
            end
        end
    end
    data.host = host;
    data.accelerated = useFast;
    data.elapsed = toc(started);
    if overrides.recordSoftAll
        save(strrep(dest, '.json', '.tmp.mat'), 'soft', 'bits');
        movefile(strrep(dest, '.json', '.tmp.mat'), strrep(dest, '.json', '.mat'), 'f');
        clear soft bits
    end
    fid = fopen([dest '.tmp'], 'w');
    fprintf(fid, '%s\n', jsonencode(data));
    fclose(fid);
    movefile([dest '.tmp'], dest, 'f');
    fprintf('%s %05d %s errors=%d %.1f s\n', job.id, shard, host, sum(data.errors), toc(started));
end
end

function plan = make_qs_plan(overrides, allocation, shard)
% Resolve the locked link implementation before using its sampler.
addpath(fullfile(fileparts(fileparts(fileparts(fileparts(fileparts(mfilename('fullpath')))))), 'matlab', 'link'));
plan = qs_strat_sample(overrides.pathPowers, overrides.EbNoDb, ...
    [-6, -2, 0, 1.5, 3, 5, 8], allocation, 71300000 + shard);
end
