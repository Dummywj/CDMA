function l2_2_summarize(baseDir)
% Summarize L2.2 AWGN and Rayleigh BER/FER curves, compute BER=1e-3 crossings,
% write CSVs and PNG plots under results/link-realism/L2/.
if nargin < 1 || isempty(baseDir)
    baseDir = fullfile(pwd, 'results', 'link-realism', 'L2');
end
jobDir = fullfile(baseDir, 'l2_2_jobs');
jobs = l2_2_plan();
nJobs = numel(jobs);
results = cell(nJobs, 1);
for k = 1:nJobs
    f = fullfile(jobDir, sprintf('job_%03d.mat', k));
    assert(exist(f, 'file') == 2, 'Missing job result: %s', f);
    d = load(f, 'res');
    results{k} = d.res;
end

% Reference baseline BER from ai_docs/design/baseline-results.md for 0:0.25:4.0 dB
baseSnr = (0:0.25:4.0).';
baseBer = [0.187194; 0.1465586; 0.111138; 0.08021615; 0.05488672; 0.03588411; ...
           0.0224401; 0.01335807; 0.007845052; 0.00485026; 0.002945313; ...
           0.001897135; 0.001204427; 0.0007864583; 0.0004882812; 0.000375; 0.0002643229];

% --- 1) AWGN CSV & Summary ---
awgnIdx = find(arrayfun(@(j) strcmp(j.curve, 'awgn_default'), jobs));
awgnSnr = zeros(numel(awgnIdx), 1);
awgnGBer = zeros(numel(awgnIdx), 1); awgnGFer = zeros(numel(awgnIdx), 1);
awgnTBer = zeros(numel(awgnIdx), 1); awgnTFer = zeros(numel(awgnIdx), 1);
awgnTCi = zeros(numel(awgnIdx), 2);  awgnGCi = zeros(numel(awgnIdx), 2);
awgnLock = zeros(numel(awgnIdx), 1);

awgnCsv = fullfile(baseDir, 'l2_2_awgn.csv');
fid = fopen(awgnCsv, 'w');
fprintf(fid, 'ebno_db,baseline_ber,genie_ber,genie_ci_lo,genie_ci_hi,genie_fer,track_ber,track_ci_lo,track_ci_hi,track_fer,exact_lock\n');
fprintf('\n=== L2.2 Single-Path AWGN (ma_sym L=127, 3000 frames/pt) ===\n');
fprintf('| Eb/N0 | Baseline BER | Genie BER | Track BER [95%% CI] | Genie FER | Track FER | Lock |\n');
fprintf('| ---: | ---: | ---: | --- | ---: | ---: | ---: |\n');
for i = 1:numel(awgnIdx)
    r = results{awgnIdx(i)};
    awgnSnr(i) = r.job.EbNoDb;
    awgnGBer(i) = r.genieStats.ber; awgnGFer(i) = r.genieStats.fer;
    awgnTBer(i) = r.trackStats.ber; awgnTFer(i) = r.trackStats.fer;
    awgnGCi(i, :) = r.genieStats.berCi;
    awgnTCi(i, :) = r.trackStats.berCi;
    awgnLock(i) = r.fingerExactFrac;
    bIdx = find(abs(baseSnr - awgnSnr(i)) < 1e-9, 1);
    fprintf(fid, '%.2f,%.6e,%.6e,%.6e,%.6e,%.6e,%.6e,%.6e,%.6e,%.6e,%.4f\n', ...
        awgnSnr(i), baseBer(bIdx), awgnGBer(i), awgnGCi(i,1), awgnGCi(i,2), awgnGFer(i), ...
        awgnTBer(i), awgnTCi(i,1), awgnTCi(i,2), awgnTFer(i), awgnLock(i));
    fprintf('| %.2f | %.3e | %.3e | %.3e [%.3e, %.3e] | %.3e | %.3e | %.1f%% |\n', ...
        awgnSnr(i), baseBer(bIdx), awgnGBer(i), awgnTBer(i), awgnTCi(i,1), awgnTCi(i,2), ...
        awgnGFer(i), awgnTFer(i), 100*awgnLock(i));
end
fclose(fid);

xBase = crossing_log(baseSnr, baseBer, 1e-3);
xAwgnG = crossing_log(awgnSnr, awgnGBer, 1e-3);
xAwgnT = crossing_log(awgnSnr, awgnTBer, 1e-3);
fprintf('\nAWGN BER=1e-3 crossings: Baseline=%.3f dB, Genie=%.3f dB, Tracking(L=127)=%.3f dB (Track-Genie=%.3f dB, Genie-Base=%.3f dB)\n', ...
    xBase, xAwgnG, xAwgnT, xAwgnT - xAwgnG, xAwgnG - xBase);

% AWGN L=383 check
l383Idx = find(arrayfun(@(j) strcmp(j.curve, 'awgn_L383'), jobs));
l383Snr = zeros(numel(l383Idx), 1); l383TBer = zeros(numel(l383Idx), 1); l383GBer = zeros(numel(l383Idx), 1);
fprintf('\n=== L2.2 AWGN L=383 vs L=127 (Paired Realisations) ===\n');
fprintf('| Eb/N0 | Genie BER | Track L=127 | Track L=383 |\n');
fprintf('| ---: | ---: | ---: | ---: |\n');
for i = 1:numel(l383Idx)
    r = results{l383Idx(i)};
    l383Snr(i) = r.job.EbNoDb;
    l383TBer(i) = r.trackStats.ber;
    l383GBer(i) = r.genieStats.ber;
    m = find(abs(awgnSnr - l383Snr(i)) < 1e-9, 1);
    fprintf('| %.2f | %.3e | %.3e | %.3e |\n', l383Snr(i), l383GBer(i), awgnTBer(m), l383TBer(i));
end
xAwgnL383 = crossing_log(l383Snr, l383TBer, 1e-3);
fprintf('AWGN L=383 BER=1e-3 crossing: %.3f dB (Track-Genie=%.3f dB)\n', xAwgnL383, xAwgnL383 - xAwgnG);

% --- 2) Rayleigh CSV & Crossings ---
rayCurves = {'ray_3_2_7', 'ray_3_2_75', 'ray_30_2_7', 'ray_30_2_75', 'ray_100_2_7', 'ray_100_2_75', 'ray_30_eq_2_7'};
rayCsv = fullfile(baseDir, 'l2_2_rayleigh.csv');
fid = fopen(rayCsv, 'w');
fprintf(fid, 'curve,speed_kmh,geom,power,ebno_db,genie_ber,genie_ci_lo,genie_ci_hi,genie_fer,track_ber,track_ci_lo,track_ci_hi,track_fer,track_fer_ci_lo,track_fer_ci_hi,exact_lock,within1_lock,reassignments\n');

crossCsv = fullfile(baseDir, 'l2_2_crossings.csv');
fc = fopen(crossCsv, 'w');
fprintf(fc, 'curve,speed_kmh,geom,power,target_ber,genie_db,track_db,loss_db\n');
fprintf(fc, 'awgn_default,0,[2],1,1e-3,%.4f,%.4f,%.4f\n', xAwgnG, xAwgnT, xAwgnT - xAwgnG);

curveData = struct();
fprintf('\n=== L2.2 Rayleigh BER/FER Summary ===\n');
for c = 1:numel(rayCurves)
    cName = rayCurves{c};
    cIdx = find(arrayfun(@(j) strcmp(j.curve, cName), jobs));
    snrs = zeros(numel(cIdx), 1);
    gBer = zeros(numel(cIdx), 1); gFer = zeros(numel(cIdx), 1);
    tBer = zeros(numel(cIdx), 1); tFer = zeros(numel(cIdx), 1);
    tCi  = zeros(numel(cIdx), 2); gCi  = zeros(numel(cIdx), 2);
    tFerCi = zeros(numel(cIdx), 2);
    exLk = zeros(numel(cIdx), 1); w1Lk = zeros(numel(cIdx), 1); reass = zeros(numel(cIdx), 1);

    fprintf('\n--- %s (%d km/h, %s, power %s) ---\n', cName, results{cIdx(1)}.job.speedKmh, ...
        results{cIdx(1)}.job.geomLabel, results{cIdx(1)}.job.powerLabel);
    fprintf('| Eb/N0 | Genie BER [95%% CI] | Track BER [95%% CI] | Genie FER | Track FER | Exact | +-1 | Reass |\n');
    fprintf('| ---: | --- | --- | ---: | ---: | ---: | ---: | ---: |\n');
    for i = 1:numel(cIdx)
        r = results{cIdx(i)};
        snrs(i) = r.job.EbNoDb;
        gBer(i) = r.genieStats.ber; gFer(i) = r.genieStats.fer; gCi(i,:) = r.genieStats.berCi;
        tBer(i) = r.trackStats.ber; tFer(i) = r.trackStats.fer; tCi(i,:) = r.trackStats.berCi;
        tFerCi(i,:) = r.trackStats.ferCi;
        exLk(i) = r.fingerExactFrac; w1Lk(i) = r.fingerWithin1Frac; reass(i) = r.reassignmentCount;
        fprintf(fid, '%s,%d,%s,%s,%.1f,%.6e,%.6e,%.6e,%.6e,%.6e,%.6e,%.6e,%.6e,%.6e,%.6e,%.4f,%.4f,%d\n', ...
            cName, r.job.speedKmh, r.job.geomLabel, r.job.powerLabel, snrs(i), ...
            gBer(i), gCi(i,1), gCi(i,2), gFer(i), tBer(i), tCi(i,1), tCi(i,2), ...
            tFer(i), tFerCi(i,1), tFerCi(i,2), exLk(i), w1Lk(i), reass(i));
        fprintf('| %.0f | %.3e [%.3e, %.3e] | %.3e [%.3e, %.3e] | %.3e | %.3e | %.1f%% | %.1f%% | %d |\n', ...
            snrs(i), gBer(i), gCi(i,1), gCi(i,2), tBer(i), tCi(i,1), tCi(i,2), ...
            gFer(i), tFer(i), 100*exLk(i), 100*w1Lk(i), reass(i));
    end
    curveData.(cName) = struct('snr', snrs, 'gBer', gBer, 'tBer', tBer, 'gFer', gFer, 'tFer', tFer, ...
        'gCi', gCi, 'tCi', tCi, 'speed', results{cIdx(1)}.job.speedKmh, ...
        'geom', results{cIdx(1)}.job.geomLabel, 'power', results{cIdx(1)}.job.powerLabel);

    xG3 = crossing_log(snrs, gBer, 1e-3);
    xT3 = crossing_log(snrs, tBer, 1e-3);
    xG2 = crossing_log(snrs, gBer, 1e-2);
    xT2 = crossing_log(snrs, tBer, 1e-2);
    fprintf('Crossings @1e-3: Genie=%.2f dB, Track=%.2f dB, Loss=%.2f dB | @1e-2: Genie=%.2f dB, Track=%.2f dB, Loss=%.2f dB\n', ...
        xG3, xT3, xT3 - xG3, xG2, xT2, xT2 - xG2);
    fprintf(fc, '%s,%d,%s,%s,1e-3,%.4f,%.4f,%.4f\n', cName, results{cIdx(1)}.job.speedKmh, ...
        results{cIdx(1)}.job.geomLabel, results{cIdx(1)}.job.powerLabel, xG3, xT3, xT3 - xG3);
    fprintf(fc, '%s,%d,%s,%s,1e-2,%.4f,%.4f,%.4f\n', cName, results{cIdx(1)}.job.speedKmh, ...
        results{cIdx(1)}.job.geomLabel, results{cIdx(1)}.job.powerLabel, xG2, xT2, xT2 - xG2);
end
fclose(fid);
fclose(fc);

% --- 3) Plots ---
% Plot 1: AWGN BER & FER
fig1 = figure('Visible', 'off', 'Position', [100 100 1000 420]);
subplot(1, 2, 1);
semilogy(baseSnr, baseBer, 'k--', 'LineWidth', 1.4); hold on;
semilogy(awgnSnr, awgnGBer, 'b-o', 'LineWidth', 1.5, 'MarkerSize', 5);
semilogy(awgnSnr, awgnTBer, 'r-s', 'LineWidth', 1.5, 'MarkerSize', 5);
semilogy(l383Snr, l383TBer, 'g^', 'LineWidth', 1.4, 'MarkerSize', 6);
yline(1e-3, ':', 'Color', [0.5 0.5 0.5]);
grid on; xlabel('E_b/N_0 (dB)'); ylabel('BER'); title('Single-Path AWGN BER');
legend('Baseline (v2)', 'Genie', 'Tracking (ma\_sym L=127)', 'Tracking (L=383)', 'Location', 'southwest');
ylim([1e-4 3e-1]);

subplot(1, 2, 2);
semilogy(awgnSnr, max(awgnGFer, 1e-5), 'b-o', 'LineWidth', 1.5, 'MarkerSize', 5); hold on;
semilogy(awgnSnr, max(awgnTFer, 1e-5), 'r-s', 'LineWidth', 1.5, 'MarkerSize', 5);
grid on; xlabel('E_b/N_0 (dB)'); ylabel('FER (20 ms)'); title('Single-Path AWGN FER');
legend('Genie', 'Tracking (ma\_sym L=127)', 'Location', 'southwest');
saveas(fig1, fullfile(baseDir, 'l2_2_awgn_ber_fer.png'));
close(fig1);

% Plot 2: Rayleigh BER (3 speeds x 2 geoms + equal power)
fig2 = figure('Visible', 'off', 'Position', [100 100 1150 420]);
subplot(1, 2, 1);
cols = lines(4);
cList1 = {'ray_3_2_7', 'ray_30_2_7', 'ray_100_2_7', 'ray_30_eq_2_7'};
lbls1 = {'3 km/h [2,7]', '30 km/h [2,7]', '100 km/h [2,7]', '30 km/h [2,7] eq-pwr'};
for k = 1:numel(cList1)
    d = curveData.(cList1{k});
    semilogy(d.snr, max(d.gBer, 1e-6), '--', 'Color', cols(k,:), 'LineWidth', 1.3); hold on;
    semilogy(d.snr, max(d.tBer, 1e-6), '-o', 'Color', cols(k,:), 'LineWidth', 1.5, 'MarkerSize', 5);
end
yline(1e-3, ':', 'Color', [0.5 0.5 0.5]);
grid on; xlabel('E_b/N_0 (dB)'); ylabel('BER'); title('Rayleigh [2, 7] BER (dashed=Genie, solid=Track)');
legend({'3 Genie','3 Track','30 Genie','30 Track','100 Genie','100 Track','30 eq Genie','30 eq Track'}, 'Location', 'southwest');
ylim([1e-4 3e-1]);

subplot(1, 2, 2);
cList2 = {'ray_3_2_75', 'ray_30_2_75', 'ray_100_2_75'};
for k = 1:numel(cList2)
    d = curveData.(cList2{k});
    semilogy(d.snr, max(d.gBer, 1e-6), '--', 'Color', cols(k,:), 'LineWidth', 1.3); hold on;
    semilogy(d.snr, max(d.tBer, 1e-6), '-s', 'Color', cols(k,:), 'LineWidth', 1.5, 'MarkerSize', 5);
end
yline(1e-3, ':', 'Color', [0.5 0.5 0.5]);
grid on; xlabel('E_b/N_0 (dB)'); ylabel('BER'); title('Rayleigh [2, 7.5] BER (dashed=Genie, solid=Track)');
legend({'3 Genie','3 Track','30 Genie','30 Track','100 Genie','100 Track'}, 'Location', 'southwest');
ylim([1e-4 3e-1]);
saveas(fig2, fullfile(baseDir, 'l2_2_rayleigh_ber.png'));
close(fig2);

fprintf('\nSaved L2.2 CSVs and PNG plots in %s\n', baseDir);
end

function xCross = crossing_log(snr, ber, target)
% Log-linear interpolation for Eb/N0 where ber crosses target (descending).
xCross = NaN;
for i = 1:numel(snr)-1
    if ber(i) >= target && ber(i+1) <= target && ber(i) > 0 && ber(i+1) > 0
        y1 = log10(ber(i)); y2 = log10(ber(i+1)); yt = log10(target);
        xCross = snr(i) + (yt - y1) / (y2 - y1) * (snr(i+1) - snr(i));
        return
    end
end
end
