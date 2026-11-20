function p2_qs_summarize(baseDir)
% Summarize P2 quasi-static Rayleigh curves, BER=1e-2 / 1e-3 crossings with
% paired bootstrap CIs, normalized MRC ablation, rate adaptation at 15 dB,
% and P3 per-call finger locking & 1/4-chip toggling statistics.
if nargin < 1 || isempty(baseDir)
    baseDir = fullfile(pwd, 'results', 'link-power', 'P2');
end
jobDir = fullfile(baseDir, 'qs_jobs');
jobs = p2_qs_plan();
nJobs = numel(jobs);
shards = cell(nJobs, 1);
allHosts = {};
for k = 1:nJobs
    f = fullfile(jobDir, sprintf('job_%03d.mat', k));
    assert(exist(f, 'file') == 2, 'Missing shard: %s', f);
    d = load(f, 'res');
    shards{k} = d.res;
    allHosts{end+1} = d.res.host; %#ok<AGROW>
end
fprintf('QS hosts used: %s\n', strjoin(unique(allHosts), ', '));

    function agg = gather_point(cName, snr)
        idx = find(arrayfun(@(j) strcmp(j.curve, cName) && abs(j.EbNoDb - snr) < 1e-9, jobs));
        assert(~isempty(idx), 'No shards for %s @ %.1f', cName, snr);
        agg = struct('trackBer', [], 'trackFer', [], 'genieBer', [], 'genieFer', [], ...
            'normMrcBer', [], 'normMrcFer', [], 'stratumIdx', [], ...
            'exactLock', [], 'within1Lock', [], 'meanActive', [], 'reassCount', [], ...
            'bothFoundAny', [], 'bothFoundMeas', [], 'firstLockP1', [], 'firstLockP2', [], ...
            'adjToggleCount', [], 'hUsed', [], 'hosts', {{}});
        for ii = idx
            r = shards{ii};
            agg.trackBer = [agg.trackBer; r.trackBer];
            agg.trackFer = [agg.trackFer; r.trackFer];
            agg.genieBer = [agg.genieBer; r.genieBer];
            agg.genieFer = [agg.genieFer; r.genieFer];
            agg.normMrcBer = [agg.normMrcBer; r.normMrcBer];
            agg.normMrcFer = [agg.normMrcFer; r.normMrcFer];
            agg.stratumIdx = [agg.stratumIdx; r.stratumIdx];
            agg.exactLock = [agg.exactLock; r.exactLock];
            agg.within1Lock = [agg.within1Lock; r.within1Lock];
            agg.meanActive = [agg.meanActive; r.meanActive];
            agg.reassCount = [agg.reassCount; r.reassCount];
            agg.bothFoundAny = [agg.bothFoundAny; r.bothFoundAny];
            agg.bothFoundMeas = [agg.bothFoundMeas; r.bothFoundMeas];
            agg.firstLockP1 = [agg.firstLockP1; r.firstLockP1];
            agg.firstLockP2 = [agg.firstLockP2; r.firstLockP2];
            agg.adjToggleCount = [agg.adjToggleCount; r.adjToggleCount];
            agg.hUsed = [agg.hUsed; r.hUsed];
            agg.hosts{end+1} = r.host;
            agg.weights = r.weights;
            agg.geomLabel = r.job.geomLabel;
            agg.powerLabel = r.job.powerLabel;
        end
        agg.hosts = unique(agg.hosts);
    end

% 1) Curves CSV & Crossings CSV
mainCurves = {'qs_2_7', 'qs_2_75', 'qs_eq_2_7'};
curveCsv = fullfile(baseDir, 'p2_qs_curves.csv');
fc = fopen(curveCsv, 'w');
fprintf(fc, 'curve,geom,power,ebno_db,genie_ber,genie_ci_lo,genie_ci_hi,genie_fer,track_ber,track_ci_lo,track_ci_hi,track_fer,track_fer_ci_lo,track_fer_ci_hi,hosts\n');

crossCsv = fullfile(baseDir, 'p2_qs_crossings.csv');
fx = fopen(crossCsv, 'w');
fprintf(fx, 'curve,geom,power,target_ber,genie_db,track_db,loss_db,loss_ci_lo,loss_ci_hi\n');

p3Csv = fullfile(baseDir, 'p3_finger_stats.csv');
fp3 = fopen(p3Csv, 'w');
fprintf(fp3, 'curve,geom,power,ebno_db,w_both_found,w_exact_lock,w_within1_lock,w_mean_reass,w_adj_toggle_calls,raw_adj_toggle_calls,raw_adj_toggles_total,med_first_lock_p1_fr,med_first_lock_p2_fr\n');

plotData = struct();
for ci = 1:numel(mainCurves)
    cName = mainCurves{ci};
    snrs = unique(arrayfun(@(j) j.EbNoDb, jobs(arrayfun(@(j) strcmp(j.curve, cName), jobs))));
    snrs = sort(snrs(:));
    nS = numel(snrs);
    gBer = zeros(nS, 1); tBer = zeros(nS, 1);
    gFer = zeros(nS, 1); tFer = zeros(nS, 1);
    gBootMat = zeros(nS, 2000);
    tBootMat = zeros(nS, 2000);

    fprintf('\n=== %s ===\n', cName);
    fprintf('| Eb/N0 | Genie BER [95%% CI] | Track BER [95%% CI] | Genie FER | Track FER | BothFound | Exact | +-1 | Reass | Toggles(raw) |\n');
    fprintf('| ---: | --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |\n');
    for i = 1:nS
        agg = gather_point(cName, snrs(i));
        seedB = 20279000 + ci*100 + i;
        gSt = qs_strat_stats(agg.genieBer, agg.genieFer, agg.stratumIdx, agg.weights, 2000, seedB);
        tSt = qs_strat_stats(agg.trackBer, agg.trackFer, agg.stratumIdx, agg.weights, 2000, seedB);
        gBer(i) = gSt.ber; tBer(i) = tSt.ber;
        gFer(i) = gSt.fer; tFer(i) = tSt.fer;
        gBootMat(i, :) = gSt.bootBer.';
        tBootMat(i, :) = tSt.bootBer.';

        % Weighted P3 finger stats
        wBoth = strat_mean(double(agg.bothFoundMeas), agg.stratumIdx, agg.weights);
        wEx   = strat_mean(agg.exactLock, agg.stratumIdx, agg.weights);
        wW1   = strat_mean(agg.within1Lock, agg.stratumIdx, agg.weights);
        wReas = strat_mean(agg.reassCount, agg.stratumIdx, agg.weights);
        wTogC = strat_mean(double(agg.adjToggleCount > 0), agg.stratumIdx, agg.weights);
        rawTogCalls = sum(agg.adjToggleCount > 0);
        rawTogTot   = sum(agg.adjToggleCount);
        medP1 = median(agg.firstLockP1(isfinite(agg.firstLockP1)));
        medP2 = median(agg.firstLockP2(isfinite(agg.firstLockP2)));

        fprintf(fc, '%s,"%s",%s,%.1f,%.6e,%.6e,%.6e,%.6e,%.6e,%.6e,%.6e,%.6e,%.6e,%.6e,%s\n', ...
            cName, agg.geomLabel, agg.powerLabel, snrs(i), ...
            gSt.ber, gSt.berCi(1), gSt.berCi(2), gSt.fer, ...
            tSt.ber, tSt.berCi(1), tSt.berCi(2), tSt.fer, tSt.ferCi(1), tSt.ferCi(2), ...
            strjoin(agg.hosts, '+'));
        fprintf(fp3, '%s,"%s",%s,%.1f,%.4f,%.4f,%.4f,%.4f,%.4f,%d,%d,%.1f,%.1f\n', ...
            cName, agg.geomLabel, agg.powerLabel, snrs(i), ...
            wBoth, wEx, wW1, wReas, wTogC, rawTogCalls, rawTogTot, medP1, medP2);
        fprintf('| %2.0f | %.3e [%.3e, %.3e] | %.3e [%.3e, %.3e] | %.3e | %.3e | %.1f%% | %.1f%% | %.1f%% | %.2f | %d (%d) |\n', ...
            snrs(i), gSt.ber, gSt.berCi(1), gSt.berCi(2), tSt.ber, tSt.berCi(1), tSt.berCi(2), ...
            gSt.fer, tSt.fer, 100*wBoth, 100*wEx, 100*wW1, wReas, rawTogCalls, rawTogTot);
    end

    for tgt = [1e-2, 1e-3]
        xG = crossing_log(snrs, gBer, tgt);
        xT = crossing_log(snrs, tBer, tgt);
        dLoss = nan(2000, 1);
        for b = 1:2000
            xg = crossing_log(snrs, gBootMat(:, b), tgt);
            xt = crossing_log(snrs, tBootMat(:, b), tgt);
            if isfinite(xg) && isfinite(xt), dLoss(b) = xt - xg; end
        end
        dLoss = dLoss(isfinite(dLoss));
        ciL = prctile(dLoss, [2.5, 97.5]);
        fprintf(fx, '%s,"%s",%s,%.0e,%.4f,%.4f,%.4f,%.4f,%.4f\n', ...
            cName, agg.geomLabel, agg.powerLabel, tgt, xG, xT, xT - xG, ciL(1), ciL(2));
        fprintf('  -> BER=%.0e crossing: Genie=%.3f dB, Track=%.3f dB, Loss=%+.3f dB [95%% CI: %+.3f, %+.3f]\n', ...
            tgt, xG, xT, xT - xG, ciL(1), ciL(2));
    end
    plotData.(cName) = struct('snrs', snrs, 'gBer', gBer, 'tBer', tBer, 'gFer', gFer, 'tFer', tFer);
end
fclose(fc); fclose(fx); fclose(fp3);

% 2) Normalized MRC ablation on qs_2_7 at 8, 12, 15 dB
mrcCsv = fullfile(baseDir, 'p2_norm_mrc_ablation.csv');
fm = fopen(mrcCsv, 'w');
fprintf(fm, 'ebno_db,genie_ber,unnorm_ber,unnorm_ci_lo,unnorm_ci_hi,norm_ber,norm_ci_lo,norm_ci_hi,ratio_norm_unnorm,ratio_ci_lo,ratio_ci_hi\n');
fprintf('\n=== P2 Normalized MRC Ablation (Quasi-Static [2,7], 1:0.36) ===\n');
fprintf('| Eb/N0 | Genie BER | Unnorm MRC BER [95%% CI] | Norm MRC BER [95%% CI] | Norm/Unnorm [95%% CI] |\n');
fprintf('| ---: | ---: | --- | --- | --- |\n');
for snr = [8, 12, 15]
    agg = gather_point('qs_2_7', snr);
    sd = 20279500 + snr;
    gSt = qs_strat_stats(agg.genieBer, agg.genieFer, agg.stratumIdx, agg.weights, 2000, sd);
    uSt = qs_strat_stats(agg.trackBer, agg.trackFer, agg.stratumIdx, agg.weights, 2000, sd);
    nSt = qs_strat_stats(agg.normMrcBer, agg.normMrcFer, agg.stratumIdx, agg.weights, 2000, sd);
    rat = nSt.ber / uSt.ber;
    ratCi = prctile(nSt.bootBer ./ max(uSt.bootBer, eps), [2.5, 97.5]);
    fprintf(fm, '%.1f,%.6e,%.6e,%.6e,%.6e,%.6e,%.6e,%.6e,%.4f,%.4f,%.4f\n', ...
        snr, gSt.ber, uSt.ber, uSt.berCi(1), uSt.berCi(2), nSt.ber, nSt.berCi(1), nSt.berCi(2), rat, ratCi(1), ratCi(2));
    fprintf('| %2d | %.3e | %.3e [%.3e, %.3e] | %.3e [%.3e, %.3e] | %.4fx [%.4f, %.4f] |\n', ...
        snr, gSt.ber, uSt.ber, uSt.berCi(1), uSt.berCi(2), nSt.ber, nSt.berCi(1), nSt.berCi(2), rat, ratCi(1), ratCi(2));
end
fclose(fm);

% 3) Rate adaptation in QS at 15 dB
rateCsv = fullfile(baseDir, 'p2_rate_qs.csv');
fr = fopen(rateCsv, 'w');
fprintf(fr, 'rate_bps,ebno_db,genie_ber,genie_ci_lo,genie_ci_hi,track_ber,track_ci_lo,track_ci_hi,track_fer\n');
fprintf('\n=== P2 Quasi-Static Rate Adaptation at 15 dB ([2,7], 1:0.36, paired hCalls) ===\n');
fprintf('| Rate | Genie BER [95%% CI] | Track BER [95%% CI] | Track FER |\n');
fprintf('| ---: | --- | --- | ---: |\n');
rPairs = {'qs_2_7', 9600; 'qs_4800', 4800; 'qs_2400', 2400};
for k = 1:size(rPairs, 1)
    agg = gather_point(rPairs{k, 1}, 15);
    gSt = qs_strat_stats(agg.genieBer, agg.genieFer, agg.stratumIdx, agg.weights, 2000, 20279800);
    tSt = qs_strat_stats(agg.trackBer, agg.trackFer, agg.stratumIdx, agg.weights, 2000, 20279800);
    fprintf(fr, '%d,15.0,%.6e,%.6e,%.6e,%.6e,%.6e,%.6e,%.6e\n', ...
        rPairs{k, 2}, gSt.ber, gSt.berCi(1), gSt.berCi(2), tSt.ber, tSt.berCi(1), tSt.berCi(2), tSt.fer);
    fprintf('| %d | %.3e [%.3e, %.3e] | %.3e [%.3e, %.3e] | %.3e |\n', ...
        rPairs{k, 2}, gSt.ber, gSt.berCi(1), gSt.berCi(2), tSt.ber, tSt.berCi(1), tSt.berCi(2), tSt.fer);
end
fclose(fr);

% 4) Plot QS BER curves
fig = figure('Visible', 'off', 'Position', [100 100 720 480]);
cols = lines(3);
labels = {'[2,7] 1:0.36', '[2,7.5] 1:0.36', '[2,7] 0.5:0.5'};
for ci = 1:3
    d = plotData.(mainCurves{ci});
    semilogy(d.snrs, d.gBer, '--', 'Color', cols(ci,:), 'LineWidth', 1.3, ...
        'DisplayName', [labels{ci} ' Genie']); hold on;
    semilogy(d.snrs, d.tBer, '-o', 'Color', cols(ci,:), 'LineWidth', 1.6, ...
        'DisplayName', [labels{ci} ' Track']);
end
yline(1e-3, ':k', 'BER = 10^{-3}', 'LabelHorizontalAlignment', 'left');
grid on; xlabel('E_b/N_0 (dB)'); ylabel('Average BER');
title('Quasi-Static Two-Path Rayleigh BER (IS-98 Ratios, ma\_sym L=127)');
legend('Location', 'southwest');
ylim([2e-4, 0.3]);
saveas(fig, fullfile(baseDir, 'p2_qs_ber.png'));
close(fig);
fprintf('\nSaved P2/P3 CSVs and p2_qs_ber.png under %s\n', baseDir);
end

function m = strat_mean(x, sIdx, w)
m = 0;
for s = 1:numel(w)
    vals = x(sIdx == s);
    if ~isempty(vals), m = m + w(s) * mean(vals); end
end
end

function x = crossing_log(snrs, bers, target)
x = NaN;
for i = 1:numel(snrs)-1
    if bers(i) >= target && bers(i+1) <= target && bers(i) > 0 && bers(i+1) > 0
        y1 = log10(bers(i)); y2 = log10(bers(i+1)); yt = log10(target);
        x = snrs(i) + (yt - y1) / (y2 - y1) * (snrs(i+1) - snrs(i));
        return
    end
end
end
