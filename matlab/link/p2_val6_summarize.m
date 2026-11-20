function p2_val6_summarize(baseDir)
% Summarize tighter 6 dB plain MC vs stratified estimator validation.
if nargin < 1 || isempty(baseDir)
    baseDir = fullfile(pwd, 'results', 'link-power', 'P2');
end
jobDir = fullfile(baseDir, 'val6_jobs');

mcG = []; mcGF = []; mcT = []; mcTF = []; mcS = [];
stG = []; stGF = []; stT = []; stTF = []; stS = [];
weights = [];

for k = 1:27
    f = fullfile(jobDir, sprintf('job_%02d.mat', k));
    if exist(f, 'file') ~= 2, continue; end
    d = load(f, 'res');
    r = d.res;
    if strcmp(r.mode, 'mc')
        mcG = [mcG; r.genieBer]; mcGF = [mcGF; r.genieFer];
        mcT = [mcT; r.trackBer]; mcTF = [mcTF; r.trackFer];
        mcS = [mcS; r.stratumIdx];
    else
        stG = [stG; r.genieBer]; stGF = [stGF; r.genieFer];
        stT = [stT; r.trackBer]; stTF = [stTF; r.trackFer];
        stS = [stS; r.stratumIdx];
        weights = r.weights;
    end
end

mG = qs_strat_stats(mcG, mcGF, mcS, 1.0, 2000, 20268901);
mT = qs_strat_stats(mcT, mcTF, mcS, 1.0, 2000, 20268901);
sG = qs_strat_stats(stG, stGF, stS, weights, 2000, 20268902);
sT = qs_strat_stats(stT, stTF, stS, weights, 2000, 20268902);

overlapG = (mG.berCi(1) <= sG.berCi(2)) && (sG.berCi(1) <= mG.berCi(2));
overlapT = (mT.berCi(1) <= sT.berCi(2)) && (sT.berCi(1) <= mT.berCi(2));

csvFile = fullfile(baseDir, 'p2_val6_validation.csv');
fid = fopen(csvFile, 'w');
fprintf(fid, 'method,n_calls,ebno_db,genie_ber,genie_ci_lo,genie_ci_hi,genie_rel_hw,genie_fer,track_ber,track_ci_lo,track_ci_hi,track_fer\n');
fprintf(fid, 'plain_mc,%d,6.0,%.6e,%.6e,%.6e,%.4f,%.6e,%.6e,%.6e,%.6e,%.6e\n', ...
    numel(mcG), mG.ber, mG.berCi(1), mG.berCi(2), 0.5*diff(mG.berCi)/mG.ber, mG.fer, ...
    mT.ber, mT.berCi(1), mT.berCi(2), mT.fer);
fprintf(fid, 'stratified,%d,6.0,%.6e,%.6e,%.6e,%.4f,%.6e,%.6e,%.6e,%.6e,%.6e\n', ...
    numel(stG), sG.ber, sG.berCi(1), sG.berCi(2), 0.5*diff(sG.berCi)/sG.ber, sG.fer, ...
    sT.ber, sT.berCi(1), sT.berCi(2), sT.fer);
fclose(fid);

fprintf('\n=== P2 Tighter Validation at 6 dB ([2,7], 1:0.36, L=127, 5+25 frames/call) ===\n');
fprintf('| Method | Calls | Genie BER [95%% CI] | Rel HW | Genie FER | Track BER [95%% CI] | Track FER |\n');
fprintf('| --- | ---: | --- | ---: | ---: | --- | ---: |\n');
fprintf('| Plain MC | %d | %.4e [%.4e, %.4e] | +/-%.1f%% | %.4e | %.4e [%.4e, %.4e] | %.4e |\n', ...
    numel(mcG), mG.ber, mG.berCi(1), mG.berCi(2), 50*diff(mG.berCi)/mG.ber, mG.fer, ...
    mT.ber, mT.berCi(1), mT.berCi(2), mT.fer);
fprintf('| Stratified | %d | %.4e [%.4e, %.4e] | +/-%.1f%% | %.4e | %.4e [%.4e, %.4e] | %.4e |\n', ...
    numel(stG), sG.ber, sG.berCi(1), sG.berCi(2), 50*diff(sG.berCi)/sG.ber, sG.fer, ...
    sT.ber, sT.berCi(1), sT.berCi(2), sT.fer);
fprintf('CI overlap: Genie=%d, Track=%d (rel diff Genie=%+.2f%%, Track=%+.2f%%)\n', ...
    overlapG, overlapT, 100*(sG.ber - mG.ber)/mG.ber, 100*(sT.ber - mT.ber)/mT.ber);
fprintf('Saved %s\n', csvFile);
end
