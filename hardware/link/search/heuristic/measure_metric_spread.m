function measure_metric_spread()
% Replay deinterleaved soft inputs to audit the narrower Viterbi path rails.
root = pwd;
outDir = fullfile(root, 'results', 'link-search', 'heuristic');
acceleration = fullfile(outDir, 'accelerated');
addpath('matlab/link_fx', 'matlab/link', 'matlab/fixed', 'matlab/syncrake');
widthFile = fullfile(root, 'hardware', 'link', 'widths', 'heuristic', 'heuristic_aggressive.json');
base = struct('allFixed', true, 'hwFriendly', true, 'runGenie', false, 'recordSoftAll', true, ...
    'widthTable', widthFile, 'startupFrames', 5, 'measureFrames', 9);
scenarios = ["awgn_9600", "qs_7_9600", "qs_7p5_9600", "qs_7p5_2400"];
result = cell(0, 6);
for scenario = 1:numel(scenarios)
    ov = base;
    ov.trafficRate = 9600;
    if scenario == 1
        ov.channelMode = 'awgn';
        ov.EbNoDb = 2.512;
        ov.maxFingers = 1;
        ov.measureFrames = 96;
        channels = 1;
    else
        ov.channelMode = 'quasi_static';
        ov.EbNoDb = 15.184;
        ov.maxFingers = 2;
        ov.pathPowers = [1; .36];
        ov.pathDelays = [2; 7 + .5 * (scenario >= 3)];
        if scenario == 4, ov.trafficRate = 2400; end
        plan = qs_strat_sample(ov.pathPowers, ov.EbNoDb, [], ones(1, 8), 20298914);
        channels = [plan.hCalls; 1, .6i];
    end
    soft = [];
    for trial = 1:size(channels, 1)
        ov.seed = 20290100 + 179 * scenario + trial;
        if scenario > 1, ov.staticH = channels(trial,:).'; end
        cfg = link_fx_config(ov);
        addpath(acceleration, '-begin');
        o = link_fx_run(cfg);
        rmpath(acceleration);
        soft = [soft, o.softAllStore]; %#ok<AGROW>
    end
    vit = cfg.vit;
    vit.mode = 'fixed';
    vit.input = 'soft';
    vit.terminated = true;
    vit.depth = min(vit.depth, size(soft,1)/2);
    selectedWidth = vit.metricWidth;
    vit.metricWidth = 16;
    [reference, info] = vit_decode(soft, vit);
    upper = info.maxSpread + 2 * (2^vit.q - 1);
    for width = [7, selectedWidth - 1, selectedWidth]
        vit.metricWidth = width;
        fx_log_reset();
        decoded = vit_decode(soft, vit);
        saturation = fx_report();
        pathSats = sum(saturation.Count(saturation.Node == "vit.path"));
        result(end+1,:) = {scenarios(scenario), size(soft,2), width, info.maxSpread, ...
            pathSats, nnz(decoded ~= reference)}; %#ok<AGROW>
        fprintf('%s %d bit: max normalized spread %.0f, raw bound %.0f, path saturations %d, bit changes %d\n', ...
            scenarios(scenario), width, info.maxSpread, upper, pathSats, nnz(decoded ~= reference));
    end
end
writetable(cell2table(result, 'VariableNames', {'Scenario', 'Frames', 'MetricWidth', ...
    'MaxNormalizedSpread', 'PathSaturations', 'BitChanges'}), fullfile(outDir, 'metric_spread_round2.csv'));
end
