function race_worker(schedule)
% Evaluate the same calls for every table and Eb/N0 offset in a job.
here = fileparts(mfilename('fullpath'));
root = fileparts(fileparts(fileparts(fileparts(here))));
addpath(fullfile(root, 'matlab', 'link'), fullfile(root, 'matlab', 'link_fx'), ...
    fullfile(root, 'matlab', 'link_noise'), fullfile(root, 'results', 'link-verify', 'fast'));
accelerated = @n3_fast_run;
fast = fullfile(root, 'results', 'link-search', 'bisect_extreme', 'fast');
if isfile(fullfile(fast, 'parity-passed'))
    addpath(fast);
    accelerated = @race_fast_run;
    if isfile(fullfile(fast, 'search-parity-passed'))
        accelerated = @race_searcher_run;
        if isfile(fullfile(fast, 'tx-parity-passed'))
            accelerated = @race_constellation_run;
        end
    end
end
job = jsondecode(fileread(schedule));
for k = 1:numel(job)
    item = job(k);
    if isfile(item.output), continue; end
    started = tic;
    if isfield(item, 'soft_cache') && ~isempty(item.soft_cache) && isfile(item.soft_cache)
        data = replay(item);
        data.seconds = toc(started);
        save_json(item.output, data);
        continue;
    end
    cache = isfield(item, 'soft_cache') && ~isempty(item.soft_cache);
    opts = struct('trafficRate', item.rate, 'startupFrames', 5, ...
        'measureFrames', item.frames, 'allFixed', true, 'hwFriendly', true, ...
        'widthTable', item.table, 'runGenie', false, 'recordSoftAll', cache);
    opts.EbNoDb = item.base + item.offset;
    if item.delay == 0
        opts.channelMode = 'awgn';
        opts.seed = item.seed;
        cfg = link_fx_config(opts);
        sim = run_call(cfg, accelerated);
        errors = sim.trackFrameErrors(:);
        bits = repmat(sim.measuredBits / opts.measureFrames, numel(errors), 1);
        stratum = ones(numel(errors), 1);
        weights = 1;
        active = count_active(sim, opts);
        calls = 1;
        if cache
            soft = sim.softAllStore;
            tx = sim.txBitsMeasStore;
        end
    else
        opts.channelMode = 'quasi_static';
        opts.pathPowers = [1; 0.36];
        opts.pathDelays = [2; item.delay];
        edges = [-6, -2, 0, 1.5, 3, 5, 8];
        if isfield(item, 'edges')
            edges = item.edges;
        end
        plan = qs_strat_sample(opts.pathPowers, item.base, edges, item.counts, item.seed);
        calls = plan.totalCalls;
        errors = zeros(calls, 1);
        bits = zeros(calls, 1);
        active = zeros(calls, 1);
        if cache
            soft = zeros(384, opts.measureFrames * calls);
            tx = zeros(184, opts.measureFrames * calls);
        end
        cfg = link_fx_config(opts);
        for call = 1:calls
            cfg.staticH = plan.hCalls(call, :).';
            cfg.seed = item.seed + call;
            sim = run_call(cfg, accelerated);
            errors(call) = sim.trackErrors;
            bits(call) = sim.measuredBits;
            active(call) = count_active(sim, opts);
            if cache
                indices = (call - 1) * opts.measureFrames + (1:opts.measureFrames);
                soft(:, indices) = sim.softAllStore;
                tx(:, indices) = sim.txBitsMeasStore;
            end
        end
        stratum = plan.stratumIdx(:);
        weights = plan.weights;
    end
    data = struct('errors', errors, 'bits', bits, 'stratum', stratum, ...
        'weights', weights, 'active', active, 'calls', calls, 'seconds', toc(started), ...
        'replay', false);
    if cache
        temp = [tempname(fileparts(item.soft_cache)) '.mat'];
        save(temp, 'data', 'soft', 'tx', '-v6');
        movefile(temp, item.soft_cache, 'f');
    end
    save_json(item.output, data);
    fprintf('%s — %d errors in %d bits, %.1f s\n', ...
        item.output, sum(errors), sum(bits), data.seconds);
end
end

function data = replay(item)
cached = load(item.soft_cache);
data = cached.data;
width = jsondecode(fileread(item.table));
v = width.vit;
assert(v.scale == 1 && strcmp(v.normalization, 'minimum') && v.branchWidth >= v.q + 1);
errors = zeros(item.frames, data.calls);
for frame = 1:numel(errors)
    bits = n3_decoder_mex(cached.soft(:, frame), v.q, v.shift, ...
        v.branchWidth, v.metricWidth, v.depth);
    errors(frame) = nnz(bits ~= cached.tx(:, frame));
end
if item.delay == 0
    data.errors = errors;
else
    data.errors = sum(errors, 1).';
end
data.replay = true;
end

function active = count_active(sim, opts)
measured = opts.startupFrames + (1:opts.measureFrames);
active = nnz(any(sim.fingerActiveTrace(measured, :), 2));
end

function sim = run_call(cfg, accelerated)
fx_log_reset();
sim = accelerated(cfg);
end

function save_json(path, data)
temp = [tempname(fileparts(path)) '.json'];
fid = fopen(temp, 'w');
assert(fid >= 0, 'Cannot write %s', path);
fprintf(fid, '%s\n', jsonencode(data));
fclose(fid);
movefile(temp, path, 'f');
end
