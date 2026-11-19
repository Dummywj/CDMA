function l2_1_summarize(baseDir)
% Summarize L2.1 pilot-filter and search-period tuning results, write CSVs and PNG plots.
if nargin < 1 || isempty(baseDir)
    baseDir = fullfile(pwd, 'results', 'link-realism', 'L2');
end
jobDir = fullfile(baseDir, 'l2_1_jobs');
jobs = l2_1_plan();
nJobs = numel(jobs);
results = cell(nJobs, 1);
for k = 1:nJobs
    f = fullfile(jobDir, sprintf('job_%03d.mat', k));
    assert(exist(f, 'file') == 2, 'Missing job result: %s', f);
    d = load(f, 'res');
    results{k} = d.res;
end

speeds = [3, 30, 100];
% 1) Compute local genie slope d(log10 BER)/d(Eb/N0) at each speed using (snr-1, snr, snr+1)
slopes = zeros(size(speeds));
genieMidBer = zeros(size(speeds));
ebnoMid = zeros(size(speeds));
for s = 1:numel(speeds)
    v = speeds(s);
    % Find operating point genie BER from first pilot job at this speed
    pIdx = find(arrayfun(@(j) strcmp(j.group, 'pilot') && j.speedKmh == v, jobs), 1);
    rMid = results{pIdx};
    ebnoMid(s) = rMid.job.EbNoDb;
    genieMidBer(s) = rMid.genieStats.ber;

    sIdx = find(arrayfun(@(j) strcmp(j.group, 'slope') && j.speedKmh == v, jobs));
    x = [ebnoMid(s)];
    y = [log10(max(genieMidBer(s), 1e-9))];
    for idx = sIdx
        x(end+1) = results{idx}.job.EbNoDb; %#ok<AGROW>
        y(end+1) = log10(max(results{idx}.genieStats.ber, 1e-9)); %#ok<AGROW>
    end
    [x, ord] = sort(x);
    y = y(ord);
    pFit = polyfit(x, y, 1);
    slopes(s) = pFit(1); % negative: log10(BER) per dB
    fprintf('Speed %3d km/h @ %.1f dB: genieBER=%.4e, local slope=%.4f dec/dB (x=[%.1f %.1f %.1f], y=[%.3e %.3e %.3e])\n', ...
        v, ebnoMid(s), genieMidBer(s), slopes(s), x(1), x(2), x(3), 10^y(1), 10^y(2), 10^y(3));
end

% 2) Pilot filter sweep table & CSV
pilotCsv = fullfile(baseDir, 'l2_1_pilot_sweep.csv');
fid = fopen(pilotCsv, 'w');
fprintf(fid, 'speed_kmh,ebno_db,filter_label,mode,param,genie_ber,genie_ci_lo,genie_ci_hi,track_ber,track_ci_lo,track_ci_hi,track_fer,ber_ratio,loss_db,exact_lock\n');

fprintf('\n=== L2.1 Pilot Filter Sweep ===\n');
fprintf('| Speed | Eb/N0 | Filter | Genie BER | Track BER [95%% CI] | Track FER | Ratio | Est. Loss (dB) |\n');
fprintf('| ---: | ---: | --- | ---: | --- | ---: | ---: | ---: |\n');

filterOrder = {'ma_sym_15','ma_sym_31','ma_sym_61','ma_sym_127','ma_sym_255', ...
               'iir_1_8','iir_1_16','iir_1_32','iir_1_64','iir_1_128'};
lossMat = nan(numel(filterOrder), numel(speeds));
ratioMat = nan(numel(filterOrder), numel(speeds));

for s = 1:numel(speeds)
    v = speeds(s);
    for fIdx = 1:numel(filterOrder)
        lbl = filterOrder{fIdx};
        jIdx = find(arrayfun(@(j) strcmp(j.group, 'pilot') && j.speedKmh == v && strcmp(j.label, lbl), jobs), 1);
        r = results{jIdx};
        gBer = r.genieStats.ber;
        tBer = r.trackStats.ber;
        ratio = tBer / max(gBer, eps);
        % dB loss = log10(tBer / gBer) / (-slope)
        lossDb = log10(max(ratio, 1e-6)) / (-slopes(s));
        lossMat(fIdx, s) = lossDb;
        ratioMat(fIdx, s) = ratio;

        if strcmp(r.job.overrides.pilotFilterMode, 'ma_sym')
            paramVal = r.job.overrides.pilotFilterLen;
        else
            paramVal = r.job.overrides.pilotIirAlpha;
        end

        fprintf(fid, '%d,%.1f,%s,%s,%.6g,%.6e,%.6e,%.6e,%.6e,%.6e,%.6e,%.6e,%.4f,%.4f,%.4f\n', ...
            v, r.job.EbNoDb, lbl, r.job.overrides.pilotFilterMode, paramVal, ...
            gBer, r.genieStats.berCi(1), r.genieStats.berCi(2), ...
            tBer, r.trackStats.berCi(1), r.trackStats.berCi(2), ...
            r.trackStats.fer, ratio, lossDb, r.fingerExactFrac);

        fprintf('| %d | %.1f | %s | %.3e | %.3e [%.3e, %.3e] | %.3e | %.2fx | %.2f |\n', ...
            v, r.job.EbNoDb, lbl, gBer, tBer, r.trackStats.berCi(1), r.trackStats.berCi(2), ...
            r.trackStats.fer, ratio, lossDb);
    end
end
fclose(fid);

% Minimax / mean loss summary across speeds
fprintf('\n=== Cross-Speed Summary (Estimated Loss in dB) ===\n');
fprintf('| Filter | 3 km/h | 30 km/h | 100 km/h | Mean | Max |\n');
fprintf('| --- | ---: | ---: | ---: | ---: | ---: |\n');
for fIdx = 1:numel(filterOrder)
    row = lossMat(fIdx, :);
    fprintf('| %s | %.2f | %.2f | %.2f | %.2f | %.2f |\n', ...
        filterOrder{fIdx}, row(1), row(2), row(3), mean(row), max(row));
end

% 3) Searcher period sweep table & CSV
searchCsv = fullfile(baseDir, 'l2_1_search_period.csv');
fid = fopen(searchCsv, 'w');
fprintf(fid, 'speed_kmh,ebno_db,period_frames,period_ms,beta,genie_ber,track_ber,track_ci_lo,track_ci_hi,track_fer,exact_lock,within1_lock,mean_active,reassignments\n');

fprintf('\n=== L2.1 Search Period Sweep ===\n');
fprintf('| Speed | Period (fr/ms) | Beta | Genie BER | Track BER [95%% CI] | Track FER | Exact | +-1 | Reassign |\n');
fprintf('| ---: | --- | ---: | ---: | --- | ---: | ---: | ---: | ---: |\n');
for v = [3, 100]
    sIdx = find(arrayfun(@(j) strcmp(j.group, 'search') && j.speedKmh == v, jobs));
    for idx = sIdx
        r = results{idx};
        P = r.job.overrides.searchPeriodFrames;
        betaP = r.job.overrides.searchAvgBeta;
        fprintf(fid, '%d,%.1f,%d,%d,%.6f,%.6e,%.6e,%.6e,%.6e,%.6e,%.4f,%.4f,%.4f,%d\n', ...
            v, r.job.EbNoDb, P, P*20, betaP, r.genieStats.ber, r.trackStats.ber, ...
            r.trackStats.berCi(1), r.trackStats.berCi(2), r.trackStats.fer, ...
            r.fingerExactFrac, r.fingerWithin1Frac, r.fingerMeanActive, r.reassignmentCount);
        fprintf('| %d | %d (%d ms) | %.4f | %.3e | %.3e [%.3e, %.3e] | %.3e | %.2f%% | %.2f%% | %d |\n', ...
            v, P, P*20, betaP, r.genieStats.ber, r.trackStats.ber, ...
            r.trackStats.berCi(1), r.trackStats.berCi(2), r.trackStats.fer, ...
            100*r.fingerExactFrac, 100*r.fingerWithin1Frac, r.reassignmentCount);
    end
end
fclose(fid);

% 4) Plot pilot filter sweep
fig = figure('Visible', 'off', 'Position', [100 100 1000 420]);
subplot(1, 2, 1);
maL = [15, 31, 61, 127, 255];
plot(maL, lossMat(1:5, 1), '-o', 'LineWidth', 1.6); hold on;
plot(maL, lossMat(1:5, 2), '-s', 'LineWidth', 1.6);
plot(maL, lossMat(1:5, 3), '-^', 'LineWidth', 1.6);
set(gca, 'XScale', 'log', 'XTick', maL);
grid on; xlabel('ma\_sym Length L (symbols)'); ylabel('Tracking - Genie Loss (dB)');
title('Symmetric MA Pilot Filter'); legend('3 km/h (8.5 dB)', '30 km/h (7.0 dB)', '100 km/h (5.0 dB)', 'Location', 'best');

subplot(1, 2, 2);
invA = [8, 16, 32, 64, 128];
plot(invA, lossMat(6:10, 1), '-o', 'LineWidth', 1.6); hold on;
plot(invA, lossMat(6:10, 2), '-s', 'LineWidth', 1.6);
plot(invA, lossMat(6:10, 3), '-^', 'LineWidth', 1.6);
set(gca, 'XScale', 'log', 'XTick', invA);
grid on; xlabel('Causal IIR 1/\alpha'); ylabel('Tracking - Genie Loss (dB)');
title('Causal One-Pole IIR Pilot Filter'); legend('3 km/h (8.5 dB)', '30 km/h (7.0 dB)', '100 km/h (5.0 dB)', 'Location', 'best');

saveas(fig, fullfile(baseDir, 'l2_1_pilot_sweep.png'));
close(fig);
fprintf('\nSaved %s, %s, and l2_1_pilot_sweep.png\n', pilotCsv, searchCsv);
end
