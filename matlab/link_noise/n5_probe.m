function n5_probe(mode, tableNumbers, verifyFast)
%N5_PROBE Record overflows, gain trace equality and repeated soft decisions.
arguments
    mode
    tableNumbers (1, :) double = []
    verifyFast (1, 1) logical = false
end
root = fileparts(fileparts(fileparts(mfilename('fullpath'))));
addpath(fullfile(root, 'matlab', 'link_fx'));
outDir = fullfile(root, 'results', 'link-noise', 'n5');
wide = jsondecode(fileread(fullfile(root, 'hardware', 'link', 'widths', 'wide_f1.json')));
opts = struct('trafficRate', 9600, 'startupFrames', 5, 'measureFrames', 6, ...
    'allFixed', true, 'hwFriendly', true, 'runGenie', false, ...
    'channelMode', 'awgn', 'EbNoDb', 2.512, 'widthTable', wide);
caseNames = ["awgn", "qs_strong", "qs_tail"];
switch mode
    case 'agc'
        opts.EbNoDb = 2.0;
        opts.seed = 20269120;
        opts.measureFrames = 40;
        opts.powerProfileFn = @(t) 10 * (t >= 0.25 & t < 0.55);
        % Match fraction and comparator constants when isolating accumulator clipping.
        opts.widthTable.nodes.agc_acc = [50, 22];
        opts.widthTable.nodes.agc_threshLo = [35, 22];
        opts.widthTable.nodes.agc_threshHi = [35, 22];
        [reference, ~] = simulate(opts);
        opts.widthTable.nodes.agc_acc = [35, 22];
        [narrow, sat] = simulate(opts);
        assert(isequal(narrow.agcGainBlocksDb, reference.agcGainBlocksDb));
        profile = narrow.powerProfileBlocksDb;
        gains = narrow.agcGainBlocksDb;
        transitions = find(diff(profile) ~= 0) + 1;
        settlingBlocks = zeros(size(transitions));
        settledGain = zeros(size(transitions));
        for i = 1:numel(transitions)
            first = transitions(i);
            last = min([transitions(transitions > first) - 1; numel(gains)]);
            settledGain(i) = median(gains(last-31:last));
            lastOutside = find(abs(gains(first:last) - settledGain(i)) > 1, 1, 'last');
            if ~isempty(lastOutside), settlingBlocks(i) = lastOutside; end
        end
        result = struct('same_gain_trace', true, 'blocks', numel(gains), ...
            'block_seconds', 0.02 * 1024 / 98304, ...
            'settling_blocks', settlingBlocks, 'settled_gain_db', settledGain, ...
            'errors', narrow.trackErrors, 'saturation', sat);
    case {'rep', 'rep_awgn'}
        opts.recordSoftAll = true;
        rows = {};
        cases = 1:numel(caseNames);
        softFormat = [9, 10];  % positive rail 0.2490
        if strcmp(mode, 'rep_awgn')
            cases = 1;
            softFormat = [12, 16];  % previously measured AWGN rail 0.0312
        end
        for rate = [4800, 2400]
            for k = cases
                for seed = 20269520:20269521
                    ov = set_channel(opts, k, seed);
                    ov.trafficRate = rate;
                    ov.widthTable.nodes.rake_soft = softFormat;
                    [reference, ~] = simulate(ov);
                    ov.widthTable.nodes.rake_repAcc = ov.widthTable.nodes.rake_soft;
                    [narrow, sat] = simulate(ov);
                    rows{end+1} = struct('rate', rate, 'channel', caseNames(k), ... %#ok<AGROW>
                        'seed', seed, 'soft_format', softFormat, ...
                        'soft_differences', nnz(narrow.softAllStore ~= reference.softAllStore), ...
                        'max_abs_soft_difference', max(abs(narrow.softAllStore - reference.softAllStore), [], 'all'), ...
                        'total_soft', numel(narrow.softAllStore), 'reference_errors', reference.trackErrors, ...
                        'narrow_errors', narrow.trackErrors, 'measured_bits', narrow.measuredBits, ...
                        'saturation', sat);
                end
            end
        end
        result = [rows{:}];
    case {'search', 'bold', 'bold_awgn'}
        rows = {};
        pattern = ['n5_' mode '_*.json'];
        cases = 1:numel(caseNames);
        if strcmp(mode, 'bold'), cases = 2:numel(caseNames); end
        if strcmp(mode, 'bold_awgn')
            cases = 1;
            pattern = 'n5_bold_*.json';
            opts.recordProbes = true;
        end
        tables = dir(fullfile(outDir, 'tables', pattern));
        if ~isempty(tableNumbers)
            number = arrayfun(@(table) str2double(table.name(end-6:end-5)), tables);
            tables = tables(ismember(number, tableNumbers));
        end
        if verifyFast
            addpath(fullfile(root, 'results', 'link-noise', 'n3', 'fast'));
            opts.recordSoftAll = true;
        end
        for t = 1:numel(tables)
            opts.widthTable = jsondecode(fileread(fullfile(tables(t).folder, tables(t).name)));
            for k = cases
                ov = set_channel(opts, k, 20269516);
                [sim, sat] = simulate(ov, verifyFast);
                row = struct('table', opts.widthTable.name, ...
                    'channel', caseNames(k), 'errors', sim.trackErrors, ...
                    'correct_fingers_fraction', sim.fingerExactFrac, 'saturation', sat);
                if strcmp(mode, 'bold_awgn')
                    h = sim.probes.hHat(:, 1);
                    row.hhat_mean = [mean(real(h)), mean(imag(h))];
                    row.pilot_mean = mean(real(sim.probes.yPilot(:, 1)));
                end
                row.fast_exact = verifyFast;
                rows{end+1} = row; %#ok<AGROW>
                fprintf('%s %s errors=%d\n', row.table, row.channel, row.errors);
            end
        end
        result = [rows{:}];
    otherwise
        error('Unknown N5 probe mode: %s', mode);
end
suffix = sprintf('_%02d', tableNumbers);
dest = fullfile(outDir, ['probe_' mode suffix '.json']);
fid = fopen(dest, 'w');
fprintf(fid, '%s\n', jsonencode(result, 'PrettyPrint', true));
fclose(fid);
end

function ov = set_channel(ov, k, seed)
ov.seed = seed;
if k == 1, return; end
ov.channelMode = 'quasi_static';
ov.EbNoDb = 15.167;
ov.pathDelays = [2; 7];
ov.pathPowers = [1; 0.36];
if k == 2
    ov.staticH = [sqrt(2.50)*exp(0.2i); sqrt(0.90)*exp(-0.6i)];
else
    ov.staticH = [sqrt(4.50)*exp(0.8i); sqrt(1.50)*exp(-0.4i)];
end
end

function [sim, sat] = simulate(ov, verifyFast)
if nargin < 2, verifyFast = false; end
cfg = link_fx_config(ov);
fx_log_reset();
sim = link_fx_run(cfg);
report = fx_report();
sat = table2struct(report(report.Count > 0, :));
if verifyFast
    accelerated = n3_fast_run(cfg);
    for field = {'softAllStore', 'trackFrameErrors', 'agcGainBlocksDb', ...
            'fingerDelaysTrace', 'fingerActiveTrace'}
        assert(isequaln(sim.(field{1}), accelerated.(field{1})), ...
            'Accelerated receiver differs at %s for %s', field{1}, ov.widthTable.name);
    end
end
end
