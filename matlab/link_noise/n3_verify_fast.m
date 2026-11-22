function n3_verify_fast(buildName)
% Compare accelerated and reference simulations with identical channel/codeword inputs.
arguments
    buildName = 'fast'
end
root = fileparts(fileparts(fileparts(mfilename('fullpath'))));
addpath(fullfile(root, 'matlab', 'link_fx'));
addpath(fullfile(root, 'results', 'link-noise', 'n3', buildName));
tables = {'hardware/link/widths/wide_f1.json', ...
    'hardware/link/noise/tables/n3_add_03.json', ...
    'results/link-noise/tables/frac_awgn_mf_acc_F4.json', ...
    'results/link-noise/tables/dec_srch_tight_qs27.json'};

for t = 1:numel(tables)
    for scenario = 1:2
        ov = struct('trafficRate', 9600, 'startupFrames', 5, 'measureFrames', 6, ...
            'seed', 70301000 + t, 'allFixed', true, 'hwFriendly', true, ...
            'runGenie', false, 'recordSoftAll', true, 'recordProbes', true, ...
            'widthTable', fullfile(root, tables{t}));
        if scenario == 1
            ov.channelMode = 'awgn';
            ov.EbNoDb = 2.512;
        else
            ov.channelMode = 'quasi_static';
            ov.pathDelays = [2; 7.5];
            ov.pathPowers = [1; 0.36];
            ov.staticH = [0.21 + 0.04i; -0.11 + 0.14i];
            ov.EbNoDb = 15.184;
        end
        cfg = link_fx_config(ov);
        fx_log_reset();
        time = tic;
        ref = link_fx_run(cfg);
        refSec = toc(time);
        fx_log_reset();
        time = tic;
        accelerated = n3_fast_run(cfg);
        fastSec = toc(time);
        fields = {'softAllStore', 'txBitsMeasStore', 'trackFrameErrors', ...
            'probes', 'agcGainBlocksDb', 'fingerDelaysTrace', 'fingerActiveTrace'};
        for field = fields
            assert(isequaln(ref.(field{1}), accelerated.(field{1})), ...
                'N3 accelerated simulation differs at %s for %s scenario %d', ...
                field{1}, tables{t}, scenario);
        end
        fprintf('%s scenario %d: exact, %.2f -> %.2f seconds\n', ...
            tables{t}, scenario, refSec, fastSec);
    end
end
end
