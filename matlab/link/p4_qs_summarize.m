function p4_qs_summarize(baseDir)
% Summarize P4 quasi-static Rayleigh curves (tailBits=true, L=127),
% BER=1e-2 / 1e-3 crossings with paired bootstrap CIs, and rate adaptation at 15 dB.
if nargin < 1 || isempty(baseDir)
    baseDir = fullfile(pwd, 'results', 'link-power', 'P4');
end
jobDir = fullfile(baseDir, 'qs_jobs');
jobs = p4_qs_plan();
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
fprintf('P4 QS hosts used: %s\n', strjoin(unique(allHosts), ', '));

    function agg = gather_point(cName, snr)
        idx = find(arrayfun(@(j) strcmp(j.curve, cName) && abs(j.EbNoDb - snr) < 1e-9, jobs));
        assert(~isempty(idx), 'No shards for %s @ %.1f', cName, snr);
        agg = struct('trackBer', [], 'trackFer', [], 'genieBer', [], 'genieFer', [], ...
            'stratumIdx', [], 'hosts', {{}});
        for ii = idx
            r = shards{ii};
            agg.trackBer = [agg.trackBer; r.trackBer];
            agg.trackFer = [agg.trackFer; r.trackFer];
            agg.genieBer = [agg.genieBer; r.genieBer];
            agg.genieFer = [agg.genieFer; r.genieFer];
            agg.stratumIdx = [agg.stratumIdx; r.stratumIdx];
            agg.hosts{end+1} = r.host;
            agg.weights = r.weights;
            agg.geomLabel = r.job.geomLabel;
            agg.powerLabel = r.job.powerLabel;
        end
        agg.hosts = unique(agg.hosts);
    end

% 1) Curves CSV & Crossings CSV
mainCurves = {'qs_2_7', 'qs_2_75', 'qs_eq_2_7'};
curveCsv = fullfile(baseDir, 'p4_qs_curves.csv');
fc = fopen(curveCsv, 'w');
fprintf(fc, 'curve,geom,power,ebno_db,genie_ber,genie_ci_lo,genie_ci_hi,genie_fer,track_ber,track_ci_lo,track_ci_hi,track_fer,track_fer_ci_lo,track_fer_ci_hi,hosts\n');

crossCsv = fullfile(baseDir, 'p4_qs_crossings.csv');
fx = fopen(crossCsv, 'w');
fprintf(fx, 'curve,geom,power,target_ber,genie_db,genie_ci_lo,genie_ci_hi,track_db,track_ci_lo,track_ci_hi,loss_db,loss_ci_lo,loss_ci_hi\n');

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

    fprintf('\n=== %s (tailBits=true) ===\n', cName);
    fprintf('| Eb/N0 | Genie BER [95%% CI] | Track BER [95%% CI] | Genie FER | Track FER | Hosts |\n');
    fprintf('| ---: | --- | --- | ---: | ---: | --- |\n');
    for i = 1:nS
        agg = gather_point(cName, snrs(i));
        seedB = 20279000 + ci*100 + i;
        gSt = qs_strat_stats(agg.genieBer, agg.genieFer, agg.stratumIdx, agg.weights, 2000, seedB);
        tSt = qs_strat_stats(agg.trackBer, agg.trackFer, agg.stratumIdx, agg.weights, 2000, seedB);
        gBer(i) = gSt.ber; tBer(i) = tSt.ber;
        gFer(i) = gSt.fer; tFer(i) = tSt.fer;
        gBootMat(i, :) = gSt.bootBer.';
        tBootMat(i, :) = tSt.bootBer.';

        hStr = strjoin(agg.hosts, '+');
        fprintf(fc, '%s,"%s",%s,%.1f,%.6e,%.6e,%.6e,%.6e,%.6e,%.6e,%.6e,%.6e,%.6e,%.6e,%s\n', ...
            cName, agg.geomLabel, agg.powerLabel, snrs(i), ...
            gSt.ber, gSt.berCi(1), gSt.berCi(2), gSt.fer, ...
            tSt.ber, tSt.berCi(1), tSt.berCi(2), tSt.fer, tSt.ferCi(1), tSt.ferCi(2), hStr);
        fprintf('| %2.0f | %.3e [%.3e, %.3e] | %.3e [%.3e, %.3e] | %.3e | %.3e | %s |\n', ...
            snrs(i), gSt.ber, gSt.berCi(1), gSt.berCi(2), tSt.ber, tSt.berCi(1), tSt.berCi(2), ...
            gSt.fer, tSt.fer, hStr);
    end

    for tgt = [1e-2, 1e-3]
        xG = crossing_log(snrs, gBer, tgt);
        xT = crossing_log(snrs, tBer, tgt);
        xgArr = nan(2000, 1); xtArr = nan(2000, 1); dLoss = nan(2000, 1);
        for b = 1:2000
            xg = crossing_log(snrs, gBootMat(:, b), tgt);
            xt = crossing_log(snrs, tBootMat(:, b), tgt);
            xgArr(b) = xg; xtArr(b) = xt;
            if isfinite(xg) && isfinite(xt), dLoss(b) = xt - xg; end
        end
        ciG = prctile(xgArr(isfinite(xgArr)), [2.5, 97.5]);
        ciT = prctile(xtArr(isfinite(xtArr)), [2.5, 97.5]);
        ciL = prctile(dLoss(isfinite(dLoss)), [2.5, 97.5]);
        fprintf(fx, '%s,"%s",%s,%.0e,%.4f,%.4f,%.4f,%.4f,%.4f,%.4f,%.4f,%.4f,%.4f\n', ...
            cName, agg.geomLabel, agg.powerLabel, tgt, ...
            xG, ciG(1), ciG(2), xT, ciT(1), ciT(2), xT - xG, ciL(1), ciL(2));
        fprintf('  -> BER=%.0e crossing: Genie=%.3f dB [%.3f, %.3f], Track=%.3f dB [%.3f, %.3f], Loss=%+.3f dB [%+.3f, %+.3f]\n', ...
            tgt, xG, ciG(1), ciG(2), xT, ciT(1), ciT(2), xT - xG, ciL(1), ciL(2));
    end
    plotData.(cName) = struct('snrs', snrs, 'gBer', gBer, 'tBer', tBer, 'gFer', gFer, 'tFer', tFer);
end
fclose(fc); fclose(fx);

% 2) Rate adaptation in QS at 15 dB
rateCsv = fullfile(baseDir, 'p4_rate_qs.csv');
fr = fopen(rateCsv, 'w');
fprintf(fr, 'rate_bps,ebno_db,genie_ber,genie_ci_lo,genie_ci_hi,track_ber,track_ci_lo,track_ci_hi,track_fer,hosts\n');
fprintf('\n=== P4 Quasi-Static Rate Adaptation at 15 dB ([2,7], 1:0.36, tailBits=true, paired hCalls) ===\n');
fprintf('| Rate | Genie BER [95%% CI] | Track BER [95%% CI] | Track FER | Hosts |\n');
fprintf('| ---: | --- | --- | ---: | --- |\n');
rPairs = {'qs_2_7', 9600; 'qs_4800', 4800; 'qs_2400', 2400};
for k = 1:size(rPairs, 1)
    agg = gather_point(rPairs{k, 1}, 15);
    gSt = qs_strat_stats(agg.genieBer, agg.genieFer, agg.stratumIdx, agg.weights, 2000, 20279800);
    tSt = qs_strat_stats(agg.trackBer, agg.trackFer, agg.stratumIdx, agg.weights, 2000, 20279800);
    hStr = strjoin(agg.hosts, '+');
    fprintf(fr, '%d,15.0,%.6e,%.6e,%.6e,%.6e,%.6e,%.6e,%.6e,%s\n', ...
        rPairs{k, 2}, gSt.ber, gSt.berCi(1), gSt.berCi(2), tSt.ber, tSt.berCi(1), tSt.berCi(2), tSt.fer, hStr);
    fprintf('| %d | %.3e [%.3e, %.3e] | %.3e [%.3e, %.3e] | %.3e | %s |\n', ...
        rPairs{k, 2}, gSt.ber, gSt.berCi(1), gSt.berCi(2), tSt.ber, tSt.berCi(1), tSt.berCi(2), tSt.fer, hStr);
end
fclose(fr);

% 3) Plot QS BER curves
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
grid on; xlabel('E_b/N_0 per payload bit (dB)'); ylabel('Average BER');
title('Quasi-Static Two-Path Rayleigh BER (8 Zero Tail Bits, Term Viterbi, L=127)');
legend('Location', 'southwest');
ylim([1e-4, 0.3]);
saveas(fig, fullfile(baseDir, 'p4_qs_ber.png'));
close(fig);
fprintf('\nSaved P4 QS CSVs and p4_qs_ber.png under %s\n', baseDir);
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
