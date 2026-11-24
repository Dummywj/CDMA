function verify_acceleration(variant)
% Compare native and accelerated MATLAB paths with the same input streams.
root = pwd;
addpath('matlab/link_fx', 'matlab/link', 'matlab/fixed', 'matlab/syncrake');
acceleration = fullfile(root, 'results', 'link-search', 'heuristic', 'accelerated');
widthDir = fullfile(root, 'hardware', 'link', 'widths');
if variant == "wide_f1"
    widthFile = fullfile(widthDir, variant + ".json");
else
    widthFile = fullfile(widthDir, 'heuristic', variant + ".json");
end
base = struct('allFixed', true, 'hwFriendly', true, 'runGenie', false, 'recordSoftAll', true, ...
    'widthTable', widthFile, 'startupFrames', 5, 'measureFrames', 18, 'seed', 2038144);
fields = {'trackFrameErrors', 'softAllStore', 'agcGainBlocksDb', ...
    'fingerDelaysTrace', 'fingerActiveTrace', 'reassignmentCount'};
for scenario = 1:3
    ov = base;
    if scenario == 1
        ov.channelMode = 'awgn';
        ov.maxFingers = 1;
        ov.EbNoDb = 2.512;
    else
        ov.channelMode = 'quasi_static';
        ov.pathDelays = [2; 7 + 0.5 * (scenario == 3)];
        ov.pathPowers = [1; .36];
        ov.staticH = [.32; .21i];
        ov.maxFingers = 2;
        ov.EbNoDb = 15.184;
        ov.trafficRate = 4800 / (scenario - 1);
        ov.powerProfileFn = @(t) 10 * (t >= .10 & t < .22) - 10 * (t >= .30);
    end
    cfg = link_fx_config(ov);
    fx_log_reset();
    start = tic;
    reference = link_fx_run(cfg);
    referenceSec = toc(start);
    addpath(acceleration, '-begin');
    assert(startsWith(which('link_fx_agc_step'), acceleration));
    assert(startsWith(which('link_fx_searcher_step'), acceleration));
    assert(startsWith(which('vit_decode'), acceleration));
    fx_log_reset();
    start = tic;
    accelerated = link_fx_run(cfg);
    acceleratedSec = toc(start);
    rmpath(acceleration);
    for k = 1:numel(fields)
        name = fields{k};
        assert(isequal(reference.(name), accelerated.(name)), 'Mismatch in %s', name);
    end
    fprintf('%s case %d matches, %.2fs stock, %.2fs accelerated\n', ...
        variant, scenario, referenceSec, acceleratedSec);
end
end
