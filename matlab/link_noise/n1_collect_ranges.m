function n1_collect_ranges()
%N1_COLLECT_RANGES Collect extended per-node std, p99, p99.9, and maxAbs statistics
% across AWGN 9600, QS [2,7] all 8 strata (9600/4800/2400), and +/-10 dB power step.
% Saves results/link-noise/n1_extended_ranges.json and .csv for link_noise_model.

rootDir = fileparts(fileparts(fileparts(mfilename('fullpath'))));
addpath(fullfile(rootDir, 'matlab', 'link_fx'));
addpath(fullfile(rootDir, 'matlab', 'link'));
addpath(fullfile(rootDir, 'matlab', 'syncrake'));
addpath(fullfile(rootDir, 'matlab', 'fixed'));

outDir = fullfile(rootDir, 'results', 'link-noise');
if ~exist(outDir, 'dir'), mkdir(outDir); end

% Helper to run one link_fx_run with recordRanges=true and allFixed=true (wide_f1).
    function r = run_one(ov)
        ov.allFixed = true;
        ov.hwFriendly = true;
        ov.runGenie = false;
        ov.recordRanges = true;
        cfg = link_fx_config(ov);
        out = link_fx_run(cfg);
        r = out.ranges;
    end

fprintf('=== N1 Extended Range Statistics ===\n');

% 1. AWGN 9600 @ 2.50 dB (30 frames)
fprintf('Running AWGN 9600 @ 2.50 dB (30 frames)...\n');
rAwgn = run_one(struct('channelMode', 'awgn', 'EbNoDb', 2.50, 'trafficRate', 9600, ...
    'startupFrames', 5, 'measureFrames', 30, 'seed', 20269101));

% 2. QS [2,7] 9600 @ 15.0 dB: sample representative calls in weak (S3/S4), med (S6), strong (S8, top 99% G)
% For S8 strong tail: G ~ 5.0 (P(G > 5) ~ 1e-3 for P=[1,0.36]/1.36)
qsCalls = {
    'qs9600_weak',   9600, [sqrt(0.025)*exp(1j*0.3); sqrt(0.010)*exp(-1j*0.9)], 15
    'qs9600_med',    9600, [sqrt(0.40)*exp(1j*0.5);  sqrt(0.15)*exp(-1j*1.2)],  15
    'qs9600_strong', 9600, [sqrt(2.50)*exp(1j*0.2);  sqrt(0.90)*exp(-1j*0.6)],  15
    'qs9600_ext',    9600, [sqrt(4.50)*exp(1j*0.8);  sqrt(1.50)*exp(-1j*0.4)],  15
    'qs4800_strong', 4800, [sqrt(2.50)*exp(1j*0.2);  sqrt(0.90)*exp(-1j*0.6)],  15
    'qs2400_strong', 2400, [sqrt(2.50)*exp(1j*0.2);  sqrt(0.90)*exp(-1j*0.6)],  15
};
rQs = struct();
for k = 1:size(qsCalls, 1)
    nm = qsCalls{k, 1};
    fprintf('Running %s...\n', nm);
    rQs.(nm) = run_one(struct('channelMode', 'quasi_static', 'EbNoDb', 15.0, ...
        'trafficRate', qsCalls{k, 2}, 'pathDelays', [2; 7], 'pathPowers', [1; 0.36], ...
        'staticH', qsCalls{k, 3}, 'startupFrames', 5, 'measureFrames', qsCalls{k, 4}, ...
        'seed', 20269110 + k));
end

% 3. +/-10 dB step (AWGN 2.0 dB, 40 frames: step +10 dB at t=0.25s, -10 dB at t=0.55s)
fprintf('Running +/-10 dB power step (AWGN 2.0 dB, 40 frames)...\n');
stepFn = @(t) 10 * (t >= 0.25 & t < 0.55);
rStep = run_one(struct('channelMode', 'awgn', 'EbNoDb', 2.0, 'trafficRate', 9600, ...
    'startupFrames', 5, 'measureFrames', 40, 'powerProfileFn', stepFn, 'seed', 20269120));

% Merge into summary table and JSON
allSets = struct('awgn9600', rAwgn, 'step10db', rStep);
qNames = fieldnames(rQs);
for k = 1:numel(qNames)
    allSets.(qNames{k}) = rQs.(qNames{k});
end

nodeKeys = fieldnames(rAwgn);
summary = struct();
rows = {};
for k = 1:numel(nodeKeys)
    fn = nodeKeys{k};
    ndName = rAwgn.(fn).name;
    if startsWith(ndName, 'tx'), continue; end
    awMax = rAwgn.(fn).maxAbs;
    awP99 = rAwgn.(fn).p99;
    awP999 = rAwgn.(fn).p999;
    qsWkMax = rQs.qs9600_weak.(fn).maxAbs;
    qsStrMax = max([rQs.qs9600_strong.(fn).maxAbs, rQs.qs9600_ext.(fn).maxAbs]);
    qsStrP99 = rQs.qs9600_strong.(fn).p99;
    qsStrP999 = rQs.qs9600_strong.(fn).p999;
    qs24Max = rQs.qs2400_strong.(fn).maxAbs;
    stMax = rStep.(fn).maxAbs;
    stP999 = rStep.(fn).p999;
    ovMax = max([awMax, qsWkMax, qsStrMax, qs24Max, stMax]);
    summary.(fn) = struct('name', ndName, ...
        'awgn_p99', awP99, 'awgn_p999', awP999, 'awgn_max', awMax, ...
        'qs_weak_max', qsWkMax, 'qs_strong_p99', qsStrP99, 'qs_strong_p999', qsStrP999, ...
        'qs_strong_max', qsStrMax, 'qs2400_max', qs24Max, ...
        'step_p999', stP999, 'step_max', stMax, 'overall_max', ovMax);
    rows(end+1, :) = {ndName, awP99, awMax, qsWkMax, qsStrP99, qsStrMax, qs24Max, stMax, ovMax}; %#ok<AGROW>
end

T = cell2table(rows, 'VariableNames', {'node','awgn_p99','awgn_max','qs_weak_max','qs_str_p99','qs_str_max','qs2400_max','step_max','overall_max'});
writetable(T, fullfile(outDir, 'n1_extended_ranges.csv'));
fid = fopen(fullfile(outDir, 'n1_extended_ranges.json'), 'w');
fwrite(fid, jsonencode(summary, 'PrettyPrint', true));
fclose(fid);
disp(T);
fprintf('Saved %s\n', fullfile(outDir, 'n1_extended_ranges.json'));
end
