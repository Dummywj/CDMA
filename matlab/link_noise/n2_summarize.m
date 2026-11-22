function summary = n2_summarize()
%N2_SUMMARIZE Summarize Phase N2 measurements vs link_noise_model predictions,
% compute paired bootstrap 95% CIs, check acceptance criterion, and save CSV/JSON/PNGs.

rootDir = fileparts(fileparts(fileparts(mfilename('fullpath'))));
addpath(fullfile(rootDir, 'hardware', 'link', 'noise'));
addpath(fullfile(rootDir, 'matlab', 'link_noise'));

outDir = fullfile(rootDir, 'results', 'link-noise');
measDir = fullfile(outDir, 'meas');
manifest = jsondecode(fileread(fullfile(outDir, 'n2_manifest.json')));
params = jsondecode(fileread(fullfile(rootDir, 'hardware', 'link', 'noise', 'noise_model_params.json')));

% Load reference baselines
refAwgn  = load_meas(measDir, 'ref_awgn_1200');
refQs90  = load_meas(measDir, 'ref_qs27_90');
refQs114 = load_meas(measDir, 'ref_qs27_114');
refQs275 = load_meas(measDir, 'ref_qs275_114');

% Inverse AWGN BER curve for exact BER -> dB conversion (accurate for small & large losses)
ebCurve = params.awgn_ber_curve.ebno_db(:);
berCurve = params.awgn_ber_curve.ber(:);
logBerCurve = log(berCurve);
hiSlope = params.awgn_ber_curve.hi_slope;
slopeQs = params.operating_points.qs_slope_per_db;

    function db = ber_to_ebno_awgn(ber)
        ber = max(1e-8, min(0.495, ber));
        lb = log(ber);
        if lb <= logBerCurve(end)
            db = ebCurve(end) + (logBerCurve(end) - lb) / hiSlope;
        elseif lb >= logBerCurve(1)
            db = ebCurve(1);
        else
            % logBerCurve is strictly decreasing
            db = interp1(flipud(logBerCurve), flipud(ebCurve), lb, 'linear');
        end
    end

jobs = manifest.jobs;
nJobs = numel(jobs);
nBoot = 2000;
rng(20261120, 'twister');

rows = {};
fprintf('=== N2 Measurement vs Theory Summary ===\n');

for k = 1:nJobs
    if iscell(jobs), job = jobs{k}; else, job = jobs(k); end
    if strcmp(job.group, 'ref'), continue; end
    m = load_meas(measDir, job.id);
    if isempty(m)
        fprintf('MISSING: %s\n', job.id);
        continue;
    end

    % Fresh model evaluation
    predFull = link_noise_model(fullfile(rootDir, job.table_path));
    scPred = predFull.scenarios.(job.scenario);
    predDb = scPred.total_loss_db;

    % Paired measurement + bootstrap 95% CI
    if strcmp(job.scenario, 'awgn_9600')
        nF = job.size;
        eRef = refAwgn.frameErrors(1:nF);
        eNew = m.frameErrors(1:nF);
        bTot = m.totalBits;
        berRef = sum(eRef) / bTot;
        berNew = sum(eNew) / bTot;
        % Exact curve inversion: Eb/N0 loss = EbNo(berRef) - EbNo(berNew)
        measDb = ber_to_ebno_awgn(berRef) - ber_to_ebno_awgn(berNew);
        bootDb = zeros(nBoot, 1);
        for b = 1:nBoot
            idx = randi(nF, nF, 1);
            bR = max(0.5, sum(eRef(idx))) / bTot;
            bN = max(0.5, sum(eNew(idx))) / bTot;
            bootDb(b) = ber_to_ebno_awgn(bR) - ber_to_ebno_awgn(bN);
        end
        ciLo = prctile(bootDb, 2.5);
        ciHi = prctile(bootDb, 97.5);
        lockFrac = 1.0;
    else
        if strcmp(job.scenario, 'qs_2_7') && job.size == 90
            refQ = refQs90;
        elseif strcmp(job.scenario, 'qs_2_7')
            refQ = refQs114;
        else
            refQ = refQs275;
        end
        berRef = refQ.ber;
        berNew = m.ber;
        measDb = log(max(berNew, 1e-9) / max(berRef, 1e-9)) / slopeQs;
        % Stratified paired bootstrap
        w = m.weights(:).';
        sIdx = m.stratumIdx(:);
        nS = numel(w);
        rRef = refQ.callErrors(:) ./ refQ.callBits(:);
        rNew = m.callErrors(:) ./ m.callBits(:);
        sMasks = cell(nS, 1);
        for s = 1:nS, sMasks{s} = find(sIdx == s); end
        bootDb = zeros(nBoot, 1);
        for b = 1:nBoot
            bR = 0; bN = 0;
            for s = 1:nS
                ix = sMasks{s};
                ns = numel(ix);
                if ns == 0, continue; end
                pick = ix(randi(ns, ns, 1));
                bR = bR + w(s) * mean(rRef(pick));
                bN = bN + w(s) * mean(rNew(pick));
            end
            bootDb(b) = log(max(bN, 1e-9) / max(bR, 1e-9)) / slopeQs;
        end
        ciLo = prctile(bootDb, 2.5);
        ciHi = prctile(bootDb, 97.5);
        lockFrac = m.meanLockFrac;
    end

    tolDb = max(0.05, 0.25 * abs(measDb));
    errDb = predDb - measDb;
    if measDb >= 0.05
        passStr = 'PASS';
        if abs(errDb) > tolDb, passStr = 'FAIL'; end
    else
        passStr = 'SMALL';
        if abs(errDb) > 0.05, passStr = 'FAIL'; end
    end

    rows(end+1, :) = {job.id, job.group, job.scenario, job.size, ...
        berRef, berNew, predDb, scPred.linear_loss_db, scPred.nonlin_loss_db, scPred.sat_loss_db, ...
        measDb, ciLo, ciHi, errDb, tolDb, passStr, double(predFull.feasible), m.overflows, lockFrac, m.host}; %#ok<AGROW>
end

T = cell2table(rows, 'VariableNames', { ...
    'id','group','scenario','size','ber_ref','ber_meas', ...
    'pred_db','pred_lin_db','pred_nonlin_db','pred_sat_db', ...
    'meas_db','ci_lo','ci_hi','err_db','tol_db','status','feasible','overflows','lock_frac','host'});
writetable(T, fullfile(outDir, 'n2_summary.csv'));

% Print group-by-group summary
groups = unique(T.group, 'stable');
for g = 1:numel(groups)
    gn = groups{g};
    sub = T(strcmp(T.group, gn), :);
    nPass = sum(strcmp(sub.status, 'PASS'));
    nSmall = sum(strcmp(sub.status, 'SMALL'));
    nFail = sum(strcmp(sub.status, 'FAIL'));
    fprintf('\n--- Group: %s (PASS=%d, SMALL=%d, FAIL=%d) ---\n', gn, nPass, nSmall, nFail);
    fprintf('%-30s | %7s | %7s | [%6s, %6s] | %+7s | %5s | %s\n', ...
        'ID', 'Pred', 'Meas', 'CI_lo', 'CI_hi', 'P-M', 'Stat', 'Ov');
    for i = 1:height(sub)
        fprintf('%-30s | %7.3f | %7.3f | [%6.3f, %6.3f] | %+7.3f | %5s | %d\n', ...
            sub.id{i}, sub.pred_db(i), sub.meas_db(i), sub.ci_lo(i), sub.ci_hi(i), ...
            sub.err_db(i), sub.status{i}, sub.overflows(i));
    end
end

% Generate plots
make_plots(T, outDir);

summary = T;
fprintf('\nSaved %s and PNG plots.\n', fullfile(outDir, 'n2_summary.csv'));
end

function m = load_meas(measDir, id)
p = fullfile(measDir, [id '.mat']);
if ~exist(p, 'file'), m = []; return; end
s = load(p, 'out');
m = s.out;
end

function make_plots(T, outDir)
% 1. Single-node fractional parity plot (AWGN & QS [2,7])
fig = figure('Visible', 'off', 'Position', [100 100 900 420]);
tiledlayout(1, 2, 'TileSpacing', 'compact', 'Padding', 'compact');

for p = 1:2
    nexttile; hold on; grid on;
    if p == 1
        sub = T(strcmp(T.group, 'n2a_frac_awgn'), :);
        title('Single-Node Fractional: AWGN 9600 (2.5 dB)');
    else
        sub = T(strcmp(T.group, 'n2b_frac_qs27'), :);
        title('Single-Node Fractional: QS [2,7] (15.0 dB)');
    end
    xMax = max([0.8, max(sub.meas_db) * 1.15, max(sub.pred_db) * 1.15]);
    xx = linspace(0, xMax, 100);
    tol = max(0.05, 0.25 * xx);
    fill([xx, fliplr(xx)], [xx + tol, fliplr(max(0, xx - tol))], [0.88 0.94 1.0], 'EdgeColor', 'none', 'FaceAlpha', 0.7);
    plot(xx, xx, 'k--', 'LineWidth', 1.2);
    errorbar(sub.meas_db, sub.pred_db, zeros(height(sub),1), zeros(height(sub),1), ...
        sub.meas_db - sub.ci_lo, sub.ci_hi - sub.meas_db, 'o', ...
        'MarkerFaceColor', [0.12 0.45 0.78], 'Color', [0.12 0.45 0.78], 'MarkerSize', 5);
    xlabel('Measured Eb/N0 Loss (dB)'); ylabel('Predicted Eb/N0 Loss (dB)');
    xlim([0 xMax]); ylim([0 xMax]);
end
exportgraphics(fig, fullfile(outDir, 'n2_single_node_parity.png'), 'Resolution', 150);
close(fig);

% 2. Non-linear curves (ADC, MF coef, Viterbi q/shift)
fig = figure('Visible', 'off', 'Position', [100 100 1100 360]);
tiledlayout(1, 3, 'TileSpacing', 'compact', 'Padding', 'compact');
for p = 1:3
    nexttile; hold on; grid on;
    if p == 1
        sub = T(strcmp(T.group, 'n2c_adc'), :);
        title('ADC x AGC targetPower (AWGN)');
    elseif p == 2
        sub = T(strcmp(T.group, 'n2c_mfcoef'), :);
        title('MF Coef Width (AWGN)');
    else
        sub = T(strcmp(T.group, 'n2c_vit'), :);
        title('Viterbi q / shift / mw (AWGN)');
    end
    idx = 1:height(sub);
    bar(idx - 0.18, sub.pred_db, 0.35, 'FaceColor', [0.2 0.55 0.85]);
    bar(idx + 0.18, sub.meas_db, 0.35, 'FaceColor', [0.9 0.45 0.2]);
    errorbar(idx + 0.18, sub.meas_db, sub.meas_db - sub.ci_lo, sub.ci_hi - sub.meas_db, 'k.', 'LineWidth', 1);
    set(gca, 'XTick', idx, 'XTickLabel', strrep(sub.id, '_', ' '), 'XTickLabelRotation', 35, 'FontSize', 7);
    ylabel('Eb/N0 Loss (dB)');
    if p == 1, legend({'Predicted', 'Measured'}, 'Location', 'northwest'); end
end
exportgraphics(fig, fullfile(outDir, 'n2_nonlin_curves.png'), 'Resolution', 150);
close(fig);

% 3. Additivity parity plot across all 3 scenarios
fig = figure('Visible', 'off', 'Position', [100 100 620 520]);
hold on; grid on;
subA = T(strcmp(T.group, 'n2e_additivity'), :);
xMax = max([0.6, max(subA.meas_db) * 1.15, max(subA.pred_db) * 1.15]);
xx = linspace(0, xMax, 100);
tol = max(0.05, 0.25 * xx);
fill([xx, fliplr(xx)], [xx + tol, fliplr(max(0, xx - tol))], [0.88 0.94 1.0], 'EdgeColor', 'none', 'FaceAlpha', 0.7);
plot(xx, xx, 'k--', 'LineWidth', 1.2);
scens = {'awgn_9600', 'qs_2_7', 'qs_2_7p5'};
cols = {[0.12 0.45 0.78], [0.85 0.33 0.10], [0.20 0.65 0.30]};
mkrs = {'o', 's', '^'};
hLeg = [];
for s = 1:3
    ss = subA(strcmp(subA.scenario, scens{s}), :);
    h = errorbar(ss.meas_db, ss.pred_db, zeros(height(ss),1), zeros(height(ss),1), ...
        ss.meas_db - ss.ci_lo, ss.ci_hi - ss.meas_db, mkrs{s}, ...
        'Color', cols{s}, 'MarkerFaceColor', cols{s}, 'MarkerSize', 6, 'LineWidth', 1.1);
    hLeg(end+1) = h; %#ok<AGROW>
end
legend(hLeg, {'AWGN 9600', 'QS [2,7]', 'QS [2,7.5]'}, 'Location', 'northwest');
xlabel('Measured Eb/N0 Loss (dB)'); ylabel('Predicted Eb/N0 Loss (dB)');
title('Additivity Check: 10 Random Multi-Node Tables x 3 Scenarios');
xlim([0 xMax]); ylim([0 xMax]);
exportgraphics(fig, fullfile(outDir, 'n2_additivity_parity.png'), 'Resolution', 150);
close(fig);
end
