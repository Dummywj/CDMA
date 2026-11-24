function extreme_worker(jobFile)
% Measure a paired, independently seeded shard using the fixed-point link.
job = jsondecode(fileread(jobFile));
outDir = fullfile(pwd, 'results', 'link-search', 'heuristic');
addpath('matlab/link_fx', 'matlab/link', 'matlab/syncrake', 'matlab/fixed');
addpath(fullfile(outDir, 'accelerated'), '-begin');
assert(exist('heuristic_kernels', 'file') == 3, 'Run prepare_acceleration.py first.');
wrapper = fullfile(outDir, 'extreme_mex');
capture = isfield(job, 'trace');
if capture && isfile(job.trace)
    saved = load(job.trace);
    replay(job.targets, saved.record, saved.traces);
    return
end

scenario = job.scenario;
isQs = ~strcmp(scenario, 'awgn');
halfChip = strcmp(scenario, 'qs_half');
base = struct('hwFriendly', true, 'allFixed', true, 'runGenie', false, ...
    'pilotFilterMode', 'ma_sym', 'pilotFilterLen', 127, 'trafficRate', 9600, ...
    'startupFrames', 5, 'measureFrames', job.frames, ...
    'widthTable', job.profile, 'maxFingers', 1, 'pathDelays', 2, ...
    'pathPowers', 1, 'channelMode', 'awgn');
base.recordSoftAll = capture;
seed = job.seed + job.shard * 101;
if isQs
    base.maxFingers = 2;
    base.pathDelays = [2; 7 + 0.5 * halfChip];
    base.pathPowers = [1; 0.36];
    base.channelMode = 'quasi_static';
    center = 15.167 + 0.017 * halfChip;
    plan = qs_strat_sample(base.pathPowers, center, [-6 -2 0 1.5 3 5 8], ...
        job.counts, seed);
    strata = plan.stratumIdx;
    weights = plan.weights;
else
    assert(mod(job.frames, 15) == 0);
    strata = ones(job.frames / 15, 1);
    weights = 1;
end

snrs = job.snrs(:).';
errors = zeros(numel(strata), numel(snrs));
bits = errors;
lock = errors;
active = errors;
numCalls = 1 + isQs * (numel(strata)-1);
traces = cell(numCalls, numel(snrs));
cfg = link_fx_config(base);
% Config derivation depends on geometry and rate. SNR, seed, and static H are
% consumed by the streaming channel and can vary between paired runs.
addpath(fullfile(outDir, 'accelerated'), '-begin');
if isfile(fullfile(wrapper, 'verified'))
    addpath(wrapper, '-begin');
end
pilotFast = fullfile(outDir, 'pilot_fast');
if isfile(fullfile(pilotFast, 'verified'))
    addpath(pilotFast, '-begin');
end
for s = 1:numel(snrs)
    cfg.EbNoDb = snrs(s);
    for i = 1:numCalls
        cfg.seed = seed + 37 + i;
        if isQs, cfg.staticH = plan.hCalls(i, :).'; end
        if capture
            out = link_fx_extreme_capture(cfg);
            traces{i,s} = struct('soft', out.softAllStore, 'tx', logical(out.txBitsMeasStore), ...
                'decodeActive', out.decodeActive, 'terminated', cfg.tailBits, ...
                'frameErrors', out.trackFrameErrors);
        else
            out = link_fx_run(cfg);
        end
        measured = cfg.startupFrames+1:cfg.startupFrames+cfg.measureFrames;
        locked = any(out.fingerActiveTrace(measured,:), 2);
        if isQs
            errors(i,s) = sum(out.trackFrameErrors);
            bits(i,s) = out.measuredBits;
            lock(i,s) = mean(locked);
            active(i,s) = out.fingerMeanActive;
        else
            errors(:,s) = sum(reshape(out.trackFrameErrors, 15, []), 1).';
            bits(:,s) = out.measuredBits / numel(strata);
            lock(:,s) = mean(reshape(locked, 15, []), 1).';
            active(:,s) = out.fingerMeanActive;
        end
    end
end
record = struct('snrs', snrs, 'strata', strata, 'weights', weights, ...
    'errors', errors, 'bits', bits, 'lock', lock, 'active', active);
write_record(job.output, record);
if capture
    % Confirm the replay path on every new trace before using it on other Viterbi settings.
    same = replay_record(job.profile.vit, record, traces, true);
    assert(isequal(same.errors, record.errors), 'Viterbi replay disagrees with streaming decode.');
    tmpTrace = job.trace + ".tmp";
    save(tmpTrace, 'record', 'traces');
    movefile(tmpTrace, job.trace, 'f');
    replay(job.targets, record, traces);
end
end

function replay(targets, record, traces)
for k = 1:numel(targets)
    target = targets(k);
    write_record(target.output, replay_record(target.vit, record, traces, false));
end
end

function record = replay_record(vit, record, traces, validate)
vit.mode = 'fixed';
vit.input = 'soft';
depth = vit.depth;
isQs = numel(record.weights) > 1;
for s = 1:size(traces, 2)
    for i = 1:size(traces, 1)
        trace = traces{i,s};
        vit.depth = min(depth, size(trace.soft, 1)/2);
        vit.terminated = trace.terminated;
        frames = size(trace.tx, 2);
        frameErrors = zeros(1, frames);
        for j = 1:frames
            if trace.decodeActive(j)
                decoded = vit_decode(trace.soft(:,j), vit);
                frameErrors(j) = nnz(decoded(1:size(trace.tx,1)) ~= trace.tx(:,j));
            else
                frameErrors(j) = nnz(trace.tx(:,j));
            end
        end
        if validate
            assert(isequal(frameErrors(:), trace.frameErrors(:)), ...
                'Viterbi replay disagrees with a measured frame.');
        end
        if isQs
            record.errors(i,s) = sum(frameErrors);
        else
            record.errors(:,s) = sum(reshape(frameErrors, 15, []), 1).';
        end
    end
end
end

function write_record(output, record)
tmp = output + ".tmp";
fid = fopen(tmp, 'w');
assert(fid >= 0, 'Could not write %s.', tmp);
fprintf(fid, '%s\n', jsonencode(record));
fclose(fid);
movefile(tmp, output, 'f');
end
