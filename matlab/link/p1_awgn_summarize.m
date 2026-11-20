function p1_awgn_summarize(baseDir)
% Summarize P1 AWGN genie invariance check and candidate ma_sym BER=1e-3 losses.
if nargin < 1 || isempty(baseDir)
    baseDir = fullfile(pwd, 'results', 'link-power', 'P1');
end
jobDir = fullfile(baseDir, 'awgn_jobs');
jobs = p1_awgn_plan();
nJobs = numel(jobs);
results = cell(nJobs, 1);
for k = 1:nJobs
    f = fullfile(jobDir, sprintf('job_%03d.mat', k));
    assert(exist(f, 'file') == 2, 'Missing job result: %s', f);
    d = load(f, 'res');
    results{k} = d.res;
end

% 1) Old vs new amplitudes Genie BER check
checkSnrs = [1.0, 2.0, 3.0];
genieCsv = fullfile(baseDir, 'p1_awgn_genie_check.csv');
fid = fopen(genieCsv, 'w');
fprintf(fid, 'ebno_db,old_genie_ber,old_ci_lo,old_ci_hi,new_genie_ber,new_ci_lo,new_ci_hi,rel_diff,old_track_ber,new_track_ber\n');
fprintf('\n=== P1 AWGN Genie BER Invariance Check (Old vs New Ratios, 3000 frames/pt) ===\n');
fprintf('| Eb/N0 | Old Genie BER [95%% CI] | New Genie BER [95%% CI] | Rel Diff | Old Track (L=127) | New Track (L=127) |\n');
fprintf('| ---: | --- | --- | ---: | ---: | ---: |\n');
for k = 1:numel(checkSnrs)
    snr = checkSnrs(k);
    iOld = find(arrayfun(@(j) strcmp(j.group, 'genie_old') && abs(j.EbNoDb - snr) < 1e-9, jobs), 1);
    iNew = find(arrayfun(@(j) strcmp(j.group, 'genie_new') && abs(j.EbNoDb - snr) < 1e-9, jobs), 1);
    rO = results{iOld}; rN = results{iNew};
    relDiff = (rN.genieStats.ber - rO.genieStats.ber) / max(rO.genieStats.ber, eps);
    fprintf(fid, '%.2f,%.6e,%.6e,%.6e,%.6e,%.6e,%.6e,%.6f,%.6e,%.6e\n', ...
        snr, rO.genieStats.ber, rO.genieStats.berCi(1), rO.genieStats.berCi(2), ...
        rN.genieStats.ber, rN.genieStats.berCi(1), rN.genieStats.berCi(2), ...
        relDiff, rO.trackStats.ber, rN.trackStats.ber);
    fprintf('| %.2f | %.4e [%.4e, %.4e] | %.4e [%.4e, %.4e] | %+.2f%% | %.4e | %.4e |\n', ...
        snr, rO.genieStats.ber, rO.genieStats.berCi(1), rO.genieStats.berCi(2), ...
        rN.genieStats.ber, rN.genieStats.berCi(1), rN.genieStats.berCi(2), ...
        100*relDiff, rO.trackStats.ber, rN.trackStats.ber);
end
fclose(fid);

% 2) AWGN candidate ma_sym L tracking-vs-genie loss at BER=1e-3
awgnSnrs = [2.5, 2.75, 3.0, 3.25, 3.5];
maLens = [15, 31, 61, 127, 255, 383, 767];
lossCsv = fullfile(baseDir, 'p1_awgn_ma_loss.csv');
fid = fopen(lossCsv, 'w');
fprintf(fid, 'filter_label,L,genie_1e3_db,track_1e3_db,loss_db,ber_3p0_genie,ber_3p0_track,ber_3p25_genie,ber_3p25_track\n');

fprintf('\n=== P1 AWGN Tracking-vs-Genie Loss at BER=1e-3 (New Ratios, 3000 frames/pt) ===\n');
fprintf('| Filter | Genie 1e-3 (dB) | Track 1e-3 (dB) | Loss (dB) | BER @ 3.00 dB (G / T) | BER @ 3.25 dB (G / T) |\n');
fprintf('| --- | ---: | ---: | ---: | --- | --- |\n');
for li = 1:numel(maLens)
    L = maLens(li);
    lbl = sprintf('ma_sym_%d', L);
    gBer = zeros(numel(awgnSnrs), 1);
    tBer = zeros(numel(awgnSnrs), 1);
    for k = 1:numel(awgnSnrs)
        jIdx = find(arrayfun(@(j) strcmp(j.group, 'awgn_ma') && strcmp(j.label, lbl) && ...
            abs(j.EbNoDb - awgnSnrs(k)) < 1e-9, jobs), 1);
        r = results{jIdx};
        gBer(k) = r.genieStats.ber;
        tBer(k) = r.trackStats.ber;
    end
    xG = crossing_log(awgnSnrs, gBer, 1e-3);
    xT = crossing_log(awgnSnrs, tBer, 1e-3);
    lossDb = xT - xG;
    i30 = find(abs(awgnSnrs - 3.0) < 1e-9, 1);
    i325 = find(abs(awgnSnrs - 3.25) < 1e-9, 1);
    fprintf(fid, '%s,%d,%.4f,%.4f,%.4f,%.6e,%.6e,%.6e,%.6e\n', ...
        lbl, L, xG, xT, lossDb, gBer(i30), tBer(i30), gBer(i325), tBer(i325));
    fprintf('| %s | %.3f | %.3f | %+.3f | %.3e / %.3e | %.3e / %.3e |\n', ...
        lbl, xG, xT, lossDb, gBer(i30), tBer(i30), gBer(i325), tBer(i325));
end
fclose(fid);
fprintf('\nSaved %s and %s\n', genieCsv, lossCsv);
end

function x = crossing_log(snrs, bers, target)
x = NaN;
for i = 1:numel(snrs)-1
    if bers(i) >= target && bers(i+1) <= target && bers(i) > 0 && bers(i+1) > 0
        y1 = log10(bers(i));
        y2 = log10(bers(i+1));
        yt = log10(target);
        x = snrs(i) + (yt - y1) / (y2 - y1) * (snrs(i+1) - snrs(i));
        return
    end
end
end
