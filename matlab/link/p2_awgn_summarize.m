function p2_awgn_summarize(baseDir)
% Summarize P2 AWGN 9600 curve (vs baseline & genie with paired crossing CI)
% and 4800/2400 rate adaptation results.
if nargin < 1 || isempty(baseDir)
    baseDir = fullfile(pwd, 'results', 'link-power', 'P2');
end
jobDir = fullfile(baseDir, 'awgn_jobs');
jobs = p2_awgn_plan();
nJobs = numel(jobs);
results = cell(nJobs, 1);
hosts = {};
for k = 1:nJobs
    f = fullfile(jobDir, sprintf('job_%03d.mat', k));
    assert(exist(f, 'file') == 2, 'Missing job: %s', f);
    d = load(f, 'res');
    results{k} = d.res;
    hosts{end+1} = d.res.host; %#ok<AGROW>
end
fprintf('AWGN hosts used: %s\n', strjoin(unique(hosts), ', '));

% Reference baseline BER from ai_docs/design/baseline-results.md for 0:0.25:4.0 dB
baseSnr = (0:0.25:4.0).';
baseBer = [0.187194; 0.1465586; 0.111138; 0.08021615; 0.05488672; 0.03588411; ...
           0.0224401; 0.01335807; 0.007845052; 0.00485026; 0.002945313; ...
           0.001897135; 0.001204427; 0.0007864583; 0.0004882812; 0.000375; 0.0002643229];

% 1) Full 9600 AWGN curve
idx96 = find(arrayfun(@(j) strcmp(j.curve, 'awgn_9600'), jobs));
snrs = zeros(numel(idx96), 1);
gBer = zeros(numel(idx96), 1); tBer = zeros(numel(idx96), 1);
gFer = zeros(numel(idx96), 1); tFer = zeros(numel(idx96), 1);
gCi  = zeros(numel(idx96), 2); tCi  = zeros(numel(idx96), 2);
lk   = zeros(numel(idx96), 1);

csvFile = fullfile(baseDir, 'p2_awgn_9600.csv');
fid = fopen(csvFile, 'w');
fprintf(fid, 'ebno_db,baseline_ber,genie_ber,genie_ci_lo,genie_ci_hi,genie_fer,track_ber,track_ci_lo,track_ci_hi,track_fer,exact_lock,host\n');
fprintf('\n=== P2 AWGN 9600 bit/s (IS-98 ratios, ma_sym L=127, 3000 frames/pt) ===\n');
fprintf('| Eb/N0 | Baseline BER | Genie BER [95%% CI] | Track BER [95%% CI] | Genie FER | Track FER | Lock |\n');
fprintf('| ---: | ---: | --- | --- | ---: | ---: | ---: |\n');
for i = 1:numel(idx96)
    r = results{idx96(i)};
    snrs(i) = r.job.EbNoDb;
    gBer(i) = r.genieStats.ber; gFer(i) = r.genieStats.fer; gCi(i,:) = r.genieStats.berCi;
    tBer(i) = r.trackStats.ber; tFer(i) = r.trackStats.fer; tCi(i,:) = r.trackStats.berCi;
    lk(i) = r.fingerExactFrac;
    bIdx = find(abs(baseSnr - snrs(i)) < 1e-9, 1);
    fprintf(fid, '%.2f,%.6e,%.6e,%.6e,%.6e,%.6e,%.6e,%.6e,%.6e,%.6e,%.4f,%s\n', ...
        snrs(i), baseBer(bIdx), gBer(i), gCi(i,1), gCi(i,2), gFer(i), ...
        tBer(i), tCi(i,1), tCi(i,2), tFer(i), lk(i), r.host);
    fprintf('| %.2f | %.3e | %.3e [%.3e, %.3e] | %.3e [%.3e, %.3e] | %.3e | %.3e | %.1f%% |\n', ...
        snrs(i), baseBer(bIdx), gBer(i), gCi(i,1), gCi(i,2), tBer(i), tCi(i,1), tCi(i,2), gFer(i), tFer(i), 100*lk(i));
end
fclose(fid);

xBase = crossing_log(baseSnr, baseBer, 1e-3);
xG = crossing_log(snrs, gBer, 1e-3);
xT = crossing_log(snrs, tBer, 1e-3);
[lossMean, lossCi] = paired_crossing_ci(results(idx96), 1e-3, 2000, 20269901);
fprintf('\nAWGN 9600 BER=1e-3 crossings: Baseline=%.3f dB, Genie=%.3f dB, Track=%.3f dB\n', xBase, xG, xT);
fprintf('Track - Genie loss at 1e-3: %+.4f dB (paired 95%% CI: [%+.4f, %+.4f] dB), Genie - Base: %+.3f dB\n', ...
    xT - xG, lossCi(1), lossCi(2), xG - xBase);
fprintf('(Bootstrap mean loss = %+.4f dB)\n', lossMean);

% 2) Rate adaptation comparison (9600 vs 4800 vs 2400)
rateSnrs = [2.0, 2.75, 3.0, 3.25, 3.5];
rateCsv = fullfile(baseDir, 'p2_awgn_rates.csv');
fid = fopen(rateCsv, 'w');
fprintf(fid, 'rate_bps,ebno_db,bits,genie_ber,genie_ci_lo,genie_ci_hi,track_ber,track_ci_lo,track_ci_hi,track_fer,host\n');

fprintf('\n=== P2 AWGN Rate Adaptation (9600 vs 4800 vs 2400 bit/s, 3000 frames/pt) ===\n');
fprintf('| Rate | Eb/N0 | Bits | Genie BER [95%% CI] | Track BER [95%% CI] | Track FER |\n');
fprintf('| ---: | ---: | ---: | --- | --- | ---: |\n');
for rate = [9600, 4800, 2400]
    cName = sprintf('awgn_%d', rate);
    rG = zeros(numel(rateSnrs), 1); rT = zeros(numel(rateSnrs), 1);
    for k = 1:numel(rateSnrs)
        jIdx = find(arrayfun(@(j) strcmp(j.curve, cName) && abs(j.EbNoDb - rateSnrs(k)) < 1e-9, jobs), 1);
        r = results{jIdx};
        rG(k) = r.genieStats.ber; rT(k) = r.trackStats.ber;
        bits = 3000 * r.payloadPerFrame;
        fprintf(fid, '%d,%.2f,%d,%.6e,%.6e,%.6e,%.6e,%.6e,%.6e,%.6e,%s\n', ...
            rate, rateSnrs(k), bits, rG(k), r.genieStats.berCi(1), r.genieStats.berCi(2), ...
            rT(k), r.trackStats.berCi(1), r.trackStats.berCi(2), r.trackStats.fer, r.host);
        fprintf('| %d | %.2f | %d | %.3e [%.3e, %.3e] | %.3e [%.3e, %.3e] | %.3e |\n', ...
            rate, rateSnrs(k), bits, rG(k), r.genieStats.berCi(1), r.genieStats.berCi(2), ...
            rT(k), r.trackStats.berCi(1), r.trackStats.berCi(2), r.trackStats.fer);
    end
    fprintf('  -> Rate %d BER=1e-3 crossing: Genie=%.3f dB, Track=%.3f dB (Loss=%+.3f dB)\n', ...
        rate, crossing_log(rateSnrs, rG, 1e-3), crossing_log(rateSnrs, rT, 1e-3), ...
        crossing_log(rateSnrs, rT, 1e-3) - crossing_log(rateSnrs, rG, 1e-3));
end
fclose(fid);

% Plot AWGN BER/FER
fig = figure('Visible', 'off', 'Position', [100 100 960 420]);
subplot(1, 2, 1);
semilogy(baseSnr, baseBer, 'k--', 'LineWidth', 1.4); hold on;
semilogy(snrs, gBer, '-o', 'LineWidth', 1.5);
semilogy(snrs, tBer, '-s', 'LineWidth', 1.5);
grid on; xlabel('E_b/N_0 (dB)'); ylabel('BER');
title('Single-Path AWGN BER (IS-98 Ratios, L=127)');
legend('Baseline (v2)', 'Genie', 'Tracking (L=127)', 'Location', 'southwest');
ylim([1e-4, 0.3]);

subplot(1, 2, 2);
semilogy(snrs, gFer, '-o', 'LineWidth', 1.5); hold on;
semilogy(snrs, tFer, '-s', 'LineWidth', 1.5);
grid on; xlabel('E_b/N_0 (dB)'); ylabel('FER');
title('Single-Path AWGN FER (20 ms Frame)');
legend('Genie', 'Tracking (L=127)', 'Location', 'southwest');
saveas(fig, fullfile(baseDir, 'p2_awgn_ber_fer.png'));
close(fig);
fprintf('Saved %s, %s, and p2_awgn_ber_fer.png\n', csvFile, rateCsv);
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

function [meanLoss, ciLoss] = paired_crossing_ci(resList, target, nBoot, seed)
% Paired block-bootstrap CI for Track - Genie crossing difference in AWGN.
nPts = numel(resList);
snrs = zeros(nPts, 1);
gBoot = zeros(nPts, nBoot);
tBoot = zeros(nPts, nBoot);
stream = RandStream('mt19937ar', 'Seed', seed);
for i = 1:nPts
    r = resList{i};
    snrs(i) = r.job.EbNoDb;
    gFe = double(r.genieFrameErrors(:));
    tFe = double(r.trackFrameErrors(:));
    nFr = numel(gFe);
    bFr = round(r.job.blockSec / 0.02);
    nBlk = floor(nFr / bFr);
    gBlk = sum(reshape(gFe(1:nBlk*bFr), bFr, nBlk), 1).' / (bFr * r.payloadPerFrame);
    tBlk = sum(reshape(tFe(1:nBlk*bFr), bFr, nBlk), 1).' / (bFr * r.payloadPerFrame);
    draw = randi(stream, nBlk, nBlk, nBoot);
    gBoot(i, :) = mean(gBlk(draw), 1);
    tBoot(i, :) = mean(tBlk(draw), 1);
end
dLoss = nan(nBoot, 1);
for b = 1:nBoot
    xg = crossing_log(snrs, gBoot(:, b), target);
    xt = crossing_log(snrs, tBoot(:, b), target);
    if isfinite(xg) && isfinite(xt)
        dLoss(b) = xt - xg;
    end
end
dLoss = dLoss(isfinite(dLoss));
meanLoss = mean(dLoss);
ciLoss = prctile(dLoss, [2.5, 97.5]);
end
