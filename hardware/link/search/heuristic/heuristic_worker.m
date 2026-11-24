function heuristic_worker(mode, scenario, shard, variant, accelerate)
if nargin < 5, accelerate = false; end
% Run one deterministic local shard from the repository root.
root = pwd;
outDir = fullfile(root, 'results', 'link-search', 'heuristic');
addpath(fullfile(root, 'matlab', 'link_fx'), fullfile(root, 'matlab', 'link'), ...
    fullfile(root, 'matlab', 'syncrake'), fullfile(root, 'matlab', 'fixed'));
if variant == "wide_f1"
    widthFile = fullfile(root, 'hardware', 'link', 'widths', 'wide_f1.json');
elseif startsWith(variant, "aggressive_")
    widthFile = fullfile(outDir, 'profiles', variant + ".json");
else
    widthFile = fullfile(root, 'hardware', 'link', 'widths', 'heuristic', variant + ".json");
end
base = struct('hwFriendly', true, 'allFixed', true, 'runGenie', false, 'widthTable', widthFile, ...
    'pilotFilterMode', 'ma_sym', 'pilotFilterLen', 127, 'trafficRate', 9600, 'startupFrames', 5);
edges = [-6 -2 0 1.5 3 5 8];
centers = [2.512 15.167 15.184];
outFile = fullfile(outDir, sprintf('%s_%s_%s_%03d.mat', mode, scenario, variant, shard));
if isfile(outFile), return; end

isStep = startsWith(scenario, "step");
isQs = startsWith(scenario, "qs") || scenario == "step_qs";
caseIndex = 1 + isQs + startsWith(scenario, "qs_half");
snrs = centers(caseIndex);
base.maxFingers = 1;
base.pathDelays = 2;
base.pathPowers = 1;
base.channelMode = 'awgn';
if isQs
    base.maxFingers = 2;
    base.pathDelays = [2; 7 + 0.5 * (caseIndex == 3)];
    base.pathPowers = [1; 0.36];
    base.channelMode = 'quasi_static';
end
if endsWith(scenario, "4800"), base.trafficRate = 4800; end
if endsWith(scenario, "2400"), base.trafficRate = 2400; end

if mode == "ranges"
    addpath(fullfile(outDir, 'instrument'), '-begin');
    heuristic_hist('reset');
end

if isStep
    % Both polarities relative to nominal, with room for steady-state checks.
    snrs = 2;
    base.powerProfileFn = @(t) 10 * double(t >= .4 & t < .8) - 10 * double(t >= 1.2 & t < 1.6);
    base.measureFrames = 95;
    base.seed = 20278100 + 100 * isQs;
    if isQs, base.staticH = [1; .6 * exp(1j * .7)] / sqrt(1.36); end
    indices = 1;
elseif isQs
    if mode == "ber"
        counts = [24 30 36 42 42 36 24 18];
        snrs = snrs + [-.35 .35];
        base.measureFrames = 12;
        stride = 12;
    elseif mode == "pilot"
        counts = 3 * ones(1, 8);
        base.measureFrames = 10;
        stride = 4;
    else
        counts = 2 * ones(1, 8);
        base.measureFrames = 8;
        stride = 4;
    end
    plan = qs_strat_sample(base.pathPowers, centers(caseIndex), edges, counts, ...
        20271104 + 117 * (mode == "ber"));
    indices = (shard-1)*stride + 1 : min(shard*stride, plan.totalCalls);
    assert(~isempty(indices), 'Invalid call shard.');
else
    if mode == "ber"
        snrs = snrs + [-.23 .23];
        base.measureFrames = 180;
    elseif mode == "pilot"
        base.measureFrames = 75;
    elseif mode == "ranges"
        base.measureFrames = 30;
    elseif mode == "ratecheck"
        base.measureFrames = 150;
    else
        base.measureFrames = 128;
    end
    base.seed = 20269501 + 397 * shard + 191 * (mode == "ber") + 12340 * (mode == "ratecheck");
    indices = 1;
end

data = cell(numel(indices), numel(snrs));
for idx = 1:numel(indices)
    for s = 1:numel(snrs)
        ov = base;
        ov.EbNoDb = snrs(s);
        if isQs && ~isStep
            ci = indices(idx);
            ov.staticH = plan.hCalls(ci, :).';
            ov.seed = 20279000 + ci + 974 * (mode == "ber");
        end
        cfg = link_fx_config(ov);
        if mode == "ranges"
            addpath(fullfile(outDir, 'instrument'), '-begin');
            assert(startsWith(which('fx_trace'), fullfile(outDir, 'instrument')));
        elseif accelerate
            addpath(fullfile(outDir, 'accelerated'), '-begin');
            assert(exist('heuristic_kernels', 'file') == 3, 'Run prepare_acceleration.py first.');
        end
        fx_log_reset();
        out = link_fx_run(cfg);
        record = struct('frameErrors', out.trackFrameErrors, 'bits', out.measuredBits, ...
            'exact', out.fingerExactFrac, 'within1', out.fingerWithin1Frac, ...
            'active', out.fingerMeanActive, 'reassignments', out.reassignmentCount);
        if mode ~= "ber"
            record.saturation = fx_report();
        end
        if isStep
            record.gain = out.agcGainBlocksDb;
            record.power = out.powerProfileBlocksDb;
            record.lock = out.fingerActiveTrace;
            record.delays = out.fingerDelaysTrace;
        end
        data{idx, s} = record;
    end
end
if isQs && ~isStep
    weights = plan.weights;
    strata = plan.stratumIdx(indices);
else
    weights = 1;
    strata = ones(numel(indices), 1);
end
if mode == "ranges"
    [moments, hist] = heuristic_hist('report');
    expected = true(size(hist, 1), 1);
    % rake.repAcc is inactive at full rate.
    expected(36) = base.trafficRate < 9600;
    assert(all(sum(hist(expected, :), 2) > 0), 'Missing node ranges.');
    writematrix(moments, replace(outFile, '.mat', '_moments.csv'));
    writematrix(hist, replace(outFile, '.mat', '_hist.csv'));
end
tmpFile = outFile + ".tmp";
save(tmpFile, 'data', 'strata', 'indices', 'snrs', 'weights');
movefile(tmpFile, outFile, 'f');
fprintf('%s %s %s shard %d done\n', mode, scenario, variant, shard);
end
