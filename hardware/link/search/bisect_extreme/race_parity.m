function race_parity(table, rate, acceleration)
% Verify that accelerator and canonical MATLAB produce identical fixed data.
here = fileparts(mfilename('fullpath'));
root = fileparts(fileparts(fileparts(fileparts(here))));
addpath(fullfile(root, 'matlab', 'link_fx'), fullfile(root, 'matlab', 'link_noise'), ...
    fullfile(root, 'results', 'link-verify', 'fast'));
accelerated = @n3_fast_run;
if nargin >= 3 && acceleration
    addpath(fullfile(root, 'results', 'link-search', 'bisect_extreme', 'fast'));
    accelerated = @race_fast_run;
    if acceleration == 3
        accelerated = @race_constellation_run;
    elseif acceleration == 2
        accelerated = @race_searcher_run;
    end
end
for delay = [0, 7, 7.5]
    opts = struct('trafficRate', rate, 'startupFrames', 5, 'measureFrames', 5, ...
        'seed', 70301025, 'allFixed', true, 'runGenie', false, ...
        'hwFriendly', true, 'recordSoftAll', true, 'recordProbes', true, ...
        'widthTable', table, 'channelMode', 'awgn', 'EbNoDb', 2.512);
    if delay
        opts.channelMode = 'quasi_static';
        opts.pathDelays = [2; delay];
        opts.pathPowers = [1; 0.36];
        opts.staticH = [0.21 + 0.04i; -0.11 + 0.14i];
        opts.EbNoDb = 15.167 + 0.017 * (delay == 7.5);
    end
    cfg = link_fx_config(opts);
    fx_log_reset();
    started = tic;
    ref = link_fx_run(cfg);
    refSeconds = toc(started);
    fx_log_reset();
    started = tic;
    fast = accelerated(cfg);
    fields = {'softAllStore', 'txBitsMeasStore', 'trackFrameErrors', ...
        'probes', 'agcGainBlocksDb', 'fingerDelaysTrace', 'fingerActiveTrace'};
    for field = fields
        assert(isequaln(ref.(field{1}), fast.(field{1})), ...
            '%s at %d bps delay %g differs at %s', table, rate, delay, field{1});
    end
    fprintf('PASS %s %d delay=%g %.2f -> %.2f s\n', ...
        table, rate, delay, refSeconds, toc(started));
end
end
