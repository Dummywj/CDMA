function f1_ranges_worker(caseId, outDir)
% Collect compact per-node range statistics (maxAbs, p50, p95, p99, p999) for F1:
%   caseId 1: AWGN 9600 @ 2.5 dB (300 frames, allFixed=true)
%   caseId 2: QS [2,7] 1:0.36 @ 15 dB (16 stratified calls = 2/stratum, allFixed=true)
%   caseId 3: P2 +/-10 dB power step, AWGN 2.0 dB (3000 frames, allFixed=true)
%   caseId 4: P2 +/-10 dB power step, Static [2,7] 2.0 dB (3000 frames, allFixed=true)
if nargin < 2 || isempty(outDir)
    outDir = fullfile(pwd, 'results', 'link-fx', 'ranges');
end
if ~exist(outDir, 'dir'), mkdir(outDir); end

fxDir = fileparts(mfilename('fullpath'));
addpath(fxDir, fullfile(fxDir, '..', 'link'), fullfile(fxDir, '..', 'syncrake'), fullfile(fxDir, '..', 'fixed'));

[~, host] = system('hostname');
host = strtrim(host);
t0 = tic;

stepFn = @(tSec) 10.0 * double(tSec >= 20.0 & tSec < 40.0);

switch caseId
    case 1
        label = 'awgn_2p5dB';
        ov = struct('channelMode', 'awgn', 'maxFingers', 1, 'EbNoDb', 2.5, ...
            'startupFrames', 5, 'measureFrames', 300, 'seed', 20269501, ...
            'hwFriendly', true, 'allFixed', true, 'recordRanges', true, 'runGenie', false);
        fx_log_reset();
        out = link_fx_run(link_fx_config(ov));
        rep = fx_report();
        res = struct('label', label, 'host', host, 'ranges', out.ranges, ...
            'ber', out.trackBer, 'overflows', sum(rep.Count), 'elapsedSec', toc(t0));

    case 2
        label = 'qs_15dB_strat16';
        plan = qs_strat_sample([1; 0.36], 15, [-6,-2,0,1.5,3,5,8], [2,2,2,2,2,2,2,2], 20271104);
        nCalls = plan.totalCalls;
        allRanges = cell(nCalls, 1);
        ovfTot = 0;
        for ci = 1:nCalls
            ov = struct('channelMode', 'quasi_static', 'pathDelays', [2; 7], 'pathPowers', [1; 0.36], ...
                'staticH', plan.hCalls(ci, :).', 'maxFingers', 2, 'EbNoDb', 15, ...
                'startupFrames', 5, 'measureFrames', 25, 'seed', 20279000 + ci, ...
                'hwFriendly', true, 'allFixed', true, 'recordRanges', true, 'runGenie', false);
            fx_log_reset();
            out = link_fx_run(link_fx_config(ov));
            rep = fx_report();
            ovfTot = ovfTot + sum(rep.Count);
            allRanges{ci} = out.ranges;
        end
        merged = merge_ranges(allRanges);
        res = struct('label', label, 'host', host, 'ranges', merged, ...
            'ber', NaN, 'overflows', ovfTot, 'elapsedSec', toc(t0));

    case 3
        label = 'step10dB_awgn_2dB';
        ov = struct('channelMode', 'awgn', 'maxFingers', 1, 'EbNoDb', 2.0, ...
            'startupFrames', 5, 'measureFrames', 3000, 'seed', 20278100, ...
            'agcMinGainDb', -48, 'agcMaxGainDb', 48, 'powerProfileFn', stepFn, ...
            'hwFriendly', true, 'allFixed', true, 'recordRanges', true, 'runGenie', false);
        fx_log_reset();
        out = link_fx_run(link_fx_config(ov));
        rep = fx_report();
        res = struct('label', label, 'host', host, 'ranges', out.ranges, ...
            'ber', out.trackBer, 'fer', out.trackFer, 'overflows', sum(rep.Count), 'elapsedSec', toc(t0));

    case 4
        label = 'step10dB_static27_2dB';
        stH = [sqrt(1/1.36); sqrt(0.36/1.36) * exp(1j * 0.7)];
        ov = struct('channelMode', 'quasi_static', 'pathDelays', [2; 7], 'pathPowers', [1; 0.36], ...
            'staticH', stH, 'maxFingers', 2, 'EbNoDb', 2.0, ...
            'startupFrames', 5, 'measureFrames', 3000, 'seed', 20278200, ...
            'agcMinGainDb', -48, 'agcMaxGainDb', 48, 'powerProfileFn', stepFn, ...
            'hwFriendly', true, 'allFixed', true, 'recordRanges', true, 'runGenie', false);
        fx_log_reset();
        out = link_fx_run(link_fx_config(ov));
        rep = fx_report();
        res = struct('label', label, 'host', host, 'ranges', out.ranges, ...
            'ber', out.trackBer, 'fer', out.trackFer, 'overflows', sum(rep.Count), 'elapsedSec', toc(t0));
    otherwise
        error('Unknown caseId %d', caseId);
end

outFile = fullfile(outDir, sprintf('range_%d_%s.mat', caseId, label));
save(outFile, 'res');
fprintf('[%s] Range case %d (%s): ovf=%d (%.1f s)\n', host, caseId, label, res.overflows, res.elapsedSec);
end

function merged = merge_ranges(cellArr)
fns = fieldnames(cellArr{1});
merged = struct();
for k = 1:numel(fns)
    fn = fns{k};
    maxAbs = 0; p50 = []; p95 = []; p99 = []; p999 = []; cnt = 0;
    for i = 1:numel(cellArr)
        if ~isfield(cellArr{i}, fn), continue; end
        s = cellArr{i}.(fn);
        maxAbs = max(maxAbs, s.maxAbs);
        p50(end+1) = s.p50; p95(end+1) = s.p95; p99(end+1) = s.p99; p999(end+1) = s.p999; %#ok<AGROW>
        cnt = cnt + s.count;
    end
    merged.(fn) = struct('name', cellArr{1}.(fn).name, 'maxAbs', maxAbs, 'count', cnt, ...
        'p50', median(p50), 'p95', max(p95), 'p99', max(p99), 'p999', max(p999));
end
end
