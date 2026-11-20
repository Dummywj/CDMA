function p4_awgn_summarize(baseDir)
% Summarize P4 AWGN 9600 curve (tailBits=true, L=127) and 4800/2400 rate adaptation crossings.
if nargin < 1 || isempty(baseDir)
    baseDir = fullfile(pwd, 'results', 'link-power', 'P4');
end
jobDir = fullfile(baseDir, 'awgn_jobs');
jobs = p4_awgn_plan();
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
fprintf('P4 AWGN hosts used: %s\n', strjoin(unique(hosts), ', '));

% 1) Full 9600 AWGN curve
idx96 = find(arrayfun(@(j) strcmp(j.curve, 'awgn_9600'), jobs));
snrs = zeros(numel(idx96), 1);
gBer = zeros(numel(idx96), 1); tBer = zeros(numel(idx96), 1);
gFer = zeros(numel(idx96), 1); tFer = zeros(numel(idx96), 1);
gCi  = zeros(numel(idx96), 2); tCi  = zeros(numel(idx96), 2);
lk   = zeros(numel(idx96), 1);

csvFile = fullfile(baseDir, 'p4_awgn_9600.csv');
fid = fopen(csvFile, 'w');
fprintf(fid, 'ebno_db,genie_ber,genie_ci_lo,genie_ci_hi,genie_fer,track_ber,track_ci_lo,track_ci_hi,track_fer,exact_lock,host\n');
fprintf('\n=== P4 AWGN 9600 bit/s (184+8 tail, term Viterbi, L=127, 3000 frames/pt) ===\n');
fprintf('| Eb/N0 | Genie BER [95%% CI] | Track BER [95%% CI] | Genie FER | Track FER | Lock |\n');
fprintf('| ---: | --- | --- | ---: | ---: | ---: |\n');
for i = 1:numel(idx96)
    r = results{idx96(i)};
    snrs(i) = r.job.EbNoDb;
    gBer(i) = r.genieStats.ber; gFer(i) = r.genieStats.fer; gCi(i,:) = r.genieStats.berCi;
    tBer(i) = r.trackStats.ber; tFer(i) = r.trackStats.fer; tCi(i,:) = r.trackStats.berCi;
    lk(i) = r.fingerExactFrac;
    fprintf(fid, '%.2f,%.6e,%.6e,%.6e,%.6e,%.6e,%.6e,%.6e,%.6e,%.4f,%s\n', ...
        snrs(i), gBer(i), gCi(i,1), gCi(i,2), gFer(i), ...
        tBer(i), tCi(i,1), tCi(i,2), tFer(i), lk(i), r.host);
    fprintf('| %.2f | %.3e [%.3e, %.3e] | %.3e [%.3e, %.3e] | %.3e | %.3e | %.1f%% |\n', ...
        snrs(i), gBer(i), gCi(i,1), gCi(i,2), tBer(i), tCi(i,1), tCi(i,2), gFer(i), tFer(i), 100*lk(i));
end
fclose(fid);

xG96 = crossing_log(snrs, gBer, 1e-3);
xT96 = crossing_log(snrs, tBer, 1e-3);
[lossMean, lossCi, gCi96, tCi96] = paired_crossing_ci(results(idx96), 1e-3, 2000, 20269901);
fprintf('\nAWGN 9600 BER=1e-3 crossings: Genie=%.3f dB [%.3f, %.3f], Track=%.3f dB [%.3f, %.3f]\n', ...
    xG96, gCi96(1), gCi96(2), xT96, tCi96(1), tCi96(2));
fprintf('Track - Genie loss at 1e-3: %+.4f dB (paired 95%% CI: [%+.4f, %+.4f] dB, boot mean %+.4f)\n', ...
    xT96 - xG96, lossCi(1), lossCi(2), lossMean);

% 2) Rate adaptation comparison (9600 vs 4800 vs 2400)
rateSnrs = [1.5, 2.0, 2.25, 2.5, 2.75, 3.0, 3.25, 3.5];
rateCsv = fullfile(baseDir, 'p4_awgn_rates.csv');
fid = fopen(rateCsv, 'w');
fprintf(fid, 'rate_bps,ebno_db,bits,genie_ber,genie_ci_lo,genie_ci_hi,track_ber,track_ci_lo,track_ci_hi,track_fer,host\n');

crossCsv = fullfile(baseDir, 'p4_awgn_crossings.csv');
fx = fopen(crossCsv, 'w');
fprintf(fx, 'rate_bps,payload_bits,genie_db,genie_ci_lo,genie_ci_hi,track_db,track_ci_lo,track_ci_hi,loss_db,loss_ci_lo,loss_ci_hi\n');

fprintf('\n=== P4 AWGN Rate Adaptation (9600/4800/2400 bit/s, tailBits=true, 3000 frames/pt) ===\n');
plotRates = struct();
for rate = [9600, 4800, 2400]
    cName = sprintf('awgn_%d', rate);
    rList = cell(numel(rateSnrs), 1);
    rG = zeros(numel(rateSnrs), 1); rT = zeros(numel(rateSnrs), 1);
    fprintf('\n--- %d bit/s ---\n', rate);
    fprintf('| Eb/N0 | Bits | Genie BER [95%% CI] | Track BER [95%% CI] | Track FER |\n');
    fprintf('| ---: | ---: | --- | --- | ---: |\n');
    for k = 1:numel(rateSnrs)
        jIdx = find(arrayfun(@(j) strcmp(j.curve, cName) && abs(j.EbNoDb - rateSnrs(k)) < 1e-9, jobs), 1);
        r = results{jIdx};
        rList{k} = r;
        rG(k) = r.genieStats.ber; rT(k) = r.trackStats.ber;
        bits = 3000 * r.payloadPerFrame;
        fprintf(fid, '%d,%.2f,%d,%.6e,%.6e,%.6e,%.6e,%.6e,%.6e,%.6e,%s\n', ...
            rate, rateSnrs(k), bits, rG(k), r.genieStats.berCi(1), r.genieStats.berCi(2), ...
            rT(k), r.trackStats.berCi(1), r.trackStats.berCi(2), r.trackStats.fer, r.host);
        fprintf('| %.2f | %d | %.3e [%.3e, %.3e] | %.3e [%.3e, %.3e] | %.3e |\n', ...
            rateSnrs(k), bits, rG(k), r.genieStats.berCi(1), r.genieStats.berCi(2), ...
            rT(k), r.trackStats.berCi(1), r.trackStats.berCi(2), r.trackStats.fer);
    end
    xG = crossing_log(rateSnrs, rG, 1e-3);
    xT = crossing_log(rateSnrs, rT, 1e-3);
    [~, lCi, gCiR, tCiR] = paired_crossing_ci(rList, 1e-3, 2000, 20269910 + rate);
    fprintf(fx, '%d,%d,%.4f,%.4f,%.4f,%.4f,%.4f,%.4f,%.4f,%.4f,%.4f\n', ...
        rate, rList{1}.payloadPerFrame, xG, gCiR(1), gCiR(2), xT, tCiR(1), tCiR(2), xT - xG, lCi(1), lCi(2));
    fprintf('  -> Rate %d BER=1e-3: Genie=%.3f dB [%.3f, %.3f], Track=%.3f dB [%.3f, %.3f], Loss=%+.3f dB [%+.3f, %+.3f]\n', ...
        rate, xG, gCiR(1), gCiR(2), xT, tCiR(1), tCiR(2), xT - xG, lCi(1), lCi(2));
    plotRates.(sprintf('r%d', rate)) = struct('snrs', rateSnrs(:), 'gBer', rG, 'tBer', rT);
end
fclose(fid); fclose(fx);

% Plot AWGN BER across 9600/4800/2400
fig = figure('Visible', 'off', 'Position', [100 100 960 420]);
subplot(1, 2, 1);
semilogy(snrs, gBer, '-o', 'LineWidth', 1.5, 'DisplayName', '9600 Genie'); hold on;
semilogy(snrs, tBer, '-s', 'LineWidth', 1.5, 'DisplayName', '9600 Track');
semilogy(plotRates.r4800.snrs, plotRates.r4800.tBer, '-^', 'LineWidth', 1.4, 'DisplayName', '4800 Track');
semilogy(plotRates.r2400.snrs, plotRates.r2400.tBer, '-d', 'LineWidth', 1.4, 'DisplayName', '2400 Track');
yline(1e-3, ':k', 'BER = 10^{-3}', 'LabelHorizontalAlignment', 'left');
grid on; xlabel('E_b/N_0 per payload bit (dB)'); ylabel('BER');
title('Single-Path AWGN BER (8 Zero Tail Bits, Term Viterbi)');
legend('Location', 'southwest');
ylim([1e-5, 0.3]);

subplot(1, 2, 2);
semilogy(snrs, gFer, '-o', 'LineWidth', 1.5, 'DisplayName', '9600 Genie'); hold on;
semilogy(snrs, tFer, '-s', 'LineWidth', 1.5, 'DisplayName', '9600 Track');
grid on; xlabel('E_b/N_0 per payload bit (dB)'); ylabel('FER');
title('Single-Path AWGN FER (9600 bit/s, 184+8)');
legend('Location', 'southwest');
saveas(fig, fullfile(baseDir, 'p4_awgn_ber_fer.png'));
close(fig);
fprintf('\nSaved %s, %s, %s, and p4_awgn_ber_fer.png\n', csvFile, rateCsv, crossCsv);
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

function [meanLoss, ciLoss, gCi, tCi] = paired_crossing_ci(resList, target, nBoot, seed)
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
xgArr = nan(nBoot, 1);
xtArr = nan(nBoot, 1);
dLoss = nan(nBoot, 1);
for b = 1:nBoot
    xg = crossing_log(snrs, gBoot(:, b), target);
    xt = crossing_log(snrs, tBoot(:, b), target);
    xgArr(b) = xg; xtArr(b) = xt;
    if isfinite(xg) && isfinite(xt)
        dLoss(b) = xt - xg;
    end
end
dLoss = dLoss(isfinite(dLoss));
meanLoss = mean(dLoss);
ciLoss = prctile(dLoss, [2.5, 97.5]);
gCi = prctile(xgArr(isfinite(xgArr)), [2.5, 97.5]);
tCi = prctile(xtArr(isfinite(xtArr)), [2.5, 97.5]);
end
