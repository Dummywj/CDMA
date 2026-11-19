function l2_3_summarize(baseDir)
% Summarize L2.3 ablation results (MRC normalization, Frozen-h, Searcher frozen vs periodic).
if nargin < 1 || isempty(baseDir)
    baseDir = fullfile(pwd, 'results', 'link-realism', 'L2');
end
jobDir = fullfile(baseDir, 'l2_3_jobs');
jobs = l2_3_plan();
nJobs = numel(jobs);
results = cell(nJobs, 1);
for k = 1:nJobs
    f = fullfile(jobDir, sprintf('job_%03d.mat', k));
    assert(exist(f, 'file') == 2, 'Missing job result: %s', f);
    d = load(f, 'res');
    results{k} = d.res;
end

% 1) MRC Normalization & Frozen-h table
mrcCsv = fullfile(baseDir, 'l2_3_mrc_ablation.csv');
fid = fopen(mrcCsv, 'w');
fprintf(fid, 'ebno_db,genie_ber,genie_fer,unnorm_ber,unnorm_ci_lo,unnorm_ci_hi,unnorm_fer,norm_ber,norm_ci_lo,norm_ci_hi,norm_fer,frozen_ber,frozen_fer,norm_over_unnorm\n');

fprintf('\n=== L2.3a MRC Normalization & Frozen-h Ablations (30 km/h, [2,7], 60 s) ===\n');
fprintf('| Eb/N0 | Genie BER | Unnorm MRC BER [95%% CI] | Norm MRC BER [95%% CI] | Ratio (Norm/Unnorm) | Unnorm FER | Norm FER | Frozen-h BER |\n');
fprintf('| ---: | ---: | --- | --- | ---: | ---: | ---: | ---: |\n');
mrcIdx = find(arrayfun(@(j) strcmp(j.group, 'mrc'), jobs));
for idx = mrcIdx
    r = results{idx};
    ratio = r.normMrcStats.ber / max(r.trackStats.ber, eps);
    fprintf(fid, '%.1f,%.6e,%.6e,%.6e,%.6e,%.6e,%.6e,%.6e,%.6e,%.6e,%.6e,%.6e,%.6e,%.4f\n', ...
        r.job.EbNoDb, r.genieStats.ber, r.genieStats.fer, ...
        r.trackStats.ber, r.trackStats.berCi(1), r.trackStats.berCi(2), r.trackStats.fer, ...
        r.normMrcStats.ber, r.normMrcStats.berCi(1), r.normMrcStats.berCi(2), r.normMrcStats.fer, ...
        r.frozenStats.ber, r.frozenStats.fer, ratio);
    fprintf('| %.0f | %.3e | %.3e [%.3e, %.3e] | %.3e [%.3e, %.3e] | %.2fx | %.3e | %.3e | %.3e |\n', ...
        r.job.EbNoDb, r.genieStats.ber, ...
        r.trackStats.ber, r.trackStats.berCi(1), r.trackStats.berCi(2), ...
        r.normMrcStats.ber, r.normMrcStats.berCi(1), r.normMrcStats.berCi(2), ...
        ratio, r.trackStats.fer, r.normMrcStats.fer, r.frozenStats.ber);
end
fclose(fid);

% 2) Searcher periodic vs frozen-after-startup table (3 km/h, 8 dB, 200 s)
srchCsv = fullfile(baseDir, 'l2_3_searcher_ablation.csv');
fid = fopen(srchCsv, 'w');
fprintf(fid, 'seed,startup_active,startup_delays,genie_ber,periodic_ber,periodic_fer,periodic_exact,periodic_reass,frozen_ber,frozen_fer,frozen_exact,ber_ratio\n');

fprintf('\n=== L2.3b Searcher Periodic vs Frozen After Startup (3 km/h, [2,7], 8 dB, 200 s) ===\n');
fprintf('| Seed | Startup Fingers | Genie BER | Periodic BER (FER) | Frozen BER (FER) | Ratio (Froz/Per) | Periodic Exact / Reass | Frozen Exact |\n');
fprintf('| ---: | --- | ---: | --- | --- | ---: | --- | ---: |\n');
seeds = unique(arrayfun(@(j) j.seed, jobs(arrayfun(@(j) strcmp(j.group, 'searcher'), jobs))));
for s = 1:numel(seeds)
    sd = seeds(s);
    pIdx = find(arrayfun(@(j) strcmp(j.group, 'searcher') && j.seed == sd && ~j.overrides.freezeSearcherAfterStartup, jobs), 1);
    fIdx = find(arrayfun(@(j) strcmp(j.group, 'searcher') && j.seed == sd &&  j.overrides.freezeSearcherAfterStartup, jobs), 1);
    rp = results{pIdx};
    rf = results{fIdx};
    ratio = rf.trackStats.ber / max(rp.trackStats.ber, eps);
    dStr = sprintf('[%s]', strjoin(arrayfun(@(d) sprintf('%.2f', d/4), rf.startupDelays(rf.startupActive), 'UniformOutput', false), ','));
    fprintf(fid, '%d,%d,"%s",%.6e,%.6e,%.6e,%.4f,%d,%.6e,%.6e,%.4f,%.4f\n', ...
        sd, sum(rf.startupActive), dStr, rp.genieStats.ber, ...
        rp.trackStats.ber, rp.trackStats.fer, rp.fingerExactFrac, rp.reassignmentCount, ...
        rf.trackStats.ber, rf.trackStats.fer, rf.fingerExactFrac, ratio);
    fprintf('| %d | %d %s | %.3e | %.3e (%.3e) | %.3e (%.3e) | %.2fx | %.1f%% / %d | %.1f%% |\n', ...
        sd, sum(rf.startupActive), dStr, rp.genieStats.ber, ...
        rp.trackStats.ber, rp.trackStats.fer, rf.trackStats.ber, rf.trackStats.fer, ...
        ratio, 100*rp.fingerExactFrac, rp.reassignmentCount, 100*rf.fingerExactFrac);
end
fclose(fid);
fprintf('\nSaved %s and %s\n', mrcCsv, srchCsv);
end
