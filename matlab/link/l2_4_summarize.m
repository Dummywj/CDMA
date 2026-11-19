function l2_4_summarize(baseDir)
% Summarize L2.4 AGC step and log-normal shadowing results, write CSV and PNG plots.
if nargin < 1 || isempty(baseDir)
    baseDir = fullfile(pwd, 'results', 'link-realism', 'L2');
end
jobDir = fullfile(baseDir, 'l2_4_jobs');
jobs = l2_4_plan();
nJobs = numel(jobs);
results = cell(nJobs, 1);
for k = 1:nJobs
    f = fullfile(jobDir, sprintf('job_%03d.mat', k));
    assert(exist(f, 'file') == 2, 'Missing job result: %s', f);
    d = load(f, 'res');
    results{k} = d.res;
end

csvFile = fullfile(baseDir, 'l2_4_agc.csv');
fid = fopen(csvFile, 'w');
fprintf(fid, 'channel,ebno_db,profile,adc,agc_mode,genie_ber,track_ber,track_ci_lo,track_ci_hi,track_fer,rec_up_ms,rec_down_ms,exact_lock\n');

fprintf('\n=== L2.4 AGC Under Large-Scale Power Change (60 s / 3000 frames) ===\n');
fprintf('| Channel | Eb/N0 | Profile | ADC | AGC | Track BER [95%% CI] | Track FER | Rec +10 dB | Rec -10 dB | Lock |\n');
fprintf('| --- | ---: | --- | --- | --- | --- | ---: | ---: | ---: | ---: |\n');
for k = 1:nJobs
    r = results{k};
    j = r.job;
    if j.agcFrozen, agcLbl = 'Frozen'; else, agcLbl = 'Continuous'; end
    fprintf(fid, '%s,%.1f,%s,%s,%s,%.6e,%.6e,%.6e,%.6e,%.6e,%.3f,%.3f,%.4f\n', ...
        j.channelMode, j.EbNoDb, j.profile, j.adcMode, agcLbl, ...
        r.genieStats.ber, r.trackStats.ber, r.trackStats.berCi(1), r.trackStats.berCi(2), ...
        r.trackStats.fer, r.recUpMs, r.recDownMs, r.fingerExactFrac);
    if isnan(r.recUpMs), upStr = '-'; else, upStr = sprintf('%.2f ms', r.recUpMs); end
    if isnan(r.recDownMs), dnStr = '-'; else, dnStr = sprintf('%.2f ms', r.recDownMs); end
    fprintf('| %s | %.1f | %s | %s | %s | %.3e [%.3e, %.3e] | %.3e | %s | %s | %.1f%% |\n', ...
        j.channelMode, j.EbNoDb, j.profile, j.adcMode, agcLbl, ...
        r.trackStats.ber, r.trackStats.berCi(1), r.trackStats.berCi(2), ...
        r.trackStats.fer, upStr, dnStr, 100*r.fingerExactFrac);
end
fclose(fid);

% Plot AGC tracking traces for Rayleigh 30 km/h (float continuous)
idxStep = find(arrayfun(@(j) strcmp(j.channelMode,'rayleigh') && strcmp(j.profile,'step') && strcmp(j.adcMode,'float') && ~j.agcFrozen, jobs), 1);
idxShad = find(arrayfun(@(j) strcmp(j.channelMode,'rayleigh') && strcmp(j.profile,'shadowing') && strcmp(j.adcMode,'float') && ~j.agcFrozen, jobs), 1);
rStep = results{idxStep};
rShad = results{idxShad};

fig = figure('Visible', 'off', 'Position', [100 100 1100 420]);
subplot(1, 2, 1);
plot((rStep.tUp - 20.0)*1e3, rStep.pwrUpDb, 'k--', 'LineWidth', 1.3); hold on;
plot((rStep.tUp - 20.0)*1e3, rStep.agcUpDb - median(rStep.agcUpDb(rStep.tUp < 20.0)), 'b-', 'LineWidth', 1.6);
plot((rStep.tDn - 40.0)*1e3, rStep.agcDnDb - median(rStep.agcUpDb(rStep.tUp < 20.0)), 'r-', 'LineWidth', 1.6);
grid on; xlabel('Time from step (ms)'); ylabel('dB');
title('AGC Step Response (Rayleigh 30 km/h, +10 / -10 dB)');
legend('Input +10 dB step', '\Delta Gain (+10 dB step)', '\Delta Gain (-10 dB step)', 'Location', 'best');

subplot(1, 2, 2);
plot(rShad.tFrame, rShad.pwrFrameDb, 'k-', 'LineWidth', 1.2); hold on;
gRef = median(rShad.agcFrameDb(rShad.tFrame >= 1));
plot(rShad.tFrame, -(rShad.agcFrameDb - gRef), 'b--', 'LineWidth', 1.2);
grid on; xlabel('Time (s)'); ylabel('Power / -Gain Offset (dB)');
title('AGC Tracking Log-Normal Shadowing (\sigma=6 dB, \tau=2 s)');
legend('Shadowing offset (dB)', '-\Delta AGC gain (dB)', 'Location', 'best');

saveas(fig, fullfile(baseDir, 'l2_4_agc_traces.png'));
close(fig);
fprintf('\nSaved %s and l2_4_agc_traces.png\n', csvFile);
end
