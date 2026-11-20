function p1_qs_summarize(baseDir)
% Summarize P1 quasi-static validation (stratified vs plain MC at 12 dB)
% and quasi-static pilot-filter sweep (ma_sym L in {61,127,255,383,767} at 18 dB).
if nargin < 1 || isempty(baseDir)
    baseDir = fullfile(pwd, 'results', 'link-power', 'P1');
end
jobDir = fullfile(baseDir, 'qs_jobs');
jobs = p1_qs_plan();
nJobs = numel(jobs);
shards = cell(nJobs, 1);
for k = 1:nJobs
    f = fullfile(jobDir, sprintf('job_%03d.mat', k));
    assert(exist(f, 'file') == 2, 'Missing shard: %s', f);
    d = load(f, 'res');
    shards{k} = d.res;
end

% Helper to assemble all shards of a (group, label)
    function agg = gather_label(grp, lbl)
        idx = find(arrayfun(@(j) strcmp(j.group, grp) && strcmp(j.label, lbl), jobs));
        assert(~isempty(idx), 'No jobs for %s/%s', grp, lbl);
        agg = struct('trackBer', [], 'trackFer', [], 'genieBer', [], 'genieFer', [], ...
            'stratumIdx', [], 'exactLock', [], 'within1Lock', [], 'reassCount', [], 'callSec', []);
        for ii = idx
            r = shards{ii};
            agg.trackBer = [agg.trackBer; r.trackBer];
            agg.trackFer = [agg.trackFer; r.trackFer];
            agg.genieBer = [agg.genieBer; r.genieBer];
            agg.genieFer = [agg.genieFer; r.genieFer];
            agg.stratumIdx = [agg.stratumIdx; r.stratumIdx];
            agg.exactLock = [agg.exactLock; r.exactLock];
            agg.within1Lock = [agg.within1Lock; r.within1Lock];
            agg.reassCount = [agg.reassCount; r.reassCount];
            agg.callSec = [agg.callSec; r.callSec];
            agg.weights = r.weights;
            agg.EbNoDb = r.job.EbNoDb;
            agg.pilotFilterLen = r.job.pilotFilterLen;
        end
    end

% 1) Stratified vs Plain MC Validation at 12 dB
mc = gather_label('val_mc', 'mc_12dB');
st12 = gather_label('val_strat', 'strat_12dB');
mcG = qs_strat_stats(mc.genieBer, mc.genieFer, mc.stratumIdx, 1.0, 2000, 20267001);
mcT = qs_strat_stats(mc.trackBer, mc.trackFer, mc.stratumIdx, 1.0, 2000, 20267001);
stG = qs_strat_stats(st12.genieBer, st12.genieFer, st12.stratumIdx, st12.weights, 2000, 20267002);
stT = qs_strat_stats(st12.trackBer, st12.trackFer, st12.stratumIdx, st12.weights, 2000, 20267002);

valCsv = fullfile(baseDir, 'p1_qs_validation.csv');
fid = fopen(valCsv, 'w');
fprintf(fid, 'method,n_calls,ebno_db,genie_ber,genie_ci_lo,genie_ci_hi,genie_rel_hw,genie_fer,track_ber,track_ci_lo,track_ci_hi,track_fer,mean_call_sec\n');
fprintf(fid, 'plain_mc,%d,12.0,%.6e,%.6e,%.6e,%.4f,%.6e,%.6e,%.6e,%.6e,%.6e,%.4f\n', ...
    numel(mc.genieBer), mcG.ber, mcG.berCi(1), mcG.berCi(2), 0.5*diff(mcG.berCi)/mcG.ber, mcG.fer, ...
    mcT.ber, mcT.berCi(1), mcT.berCi(2), mcT.fer, mean(mc.callSec));
fprintf(fid, 'stratified,%d,12.0,%.6e,%.6e,%.6e,%.4f,%.6e,%.6e,%.6e,%.6e,%.6e,%.4f\n', ...
    numel(st12.genieBer), stG.ber, stG.berCi(1), stG.berCi(2), 0.5*diff(stG.berCi)/stG.ber, stG.fer, ...
    stT.ber, stT.berCi(1), stT.berCi(2), stT.fer, mean(st12.callSec));
fclose(fid);

fprintf('\n=== P1 Quasi-Static Validation at 12 dB ([2,7], 1:0.36, L=127, 25 meas frames/call) ===\n');
fprintf('| Method | Calls | Genie BER [95%% CI] | Rel Half-Width | Genie FER | Track BER [95%% CI] | Mean s/call |\n');
fprintf('| --- | ---: | --- | ---: | ---: | --- | ---: |\n');
fprintf('| Plain MC | %d | %.4e [%.4e, %.4e] | +/-%.1f%% | %.4e | %.4e [%.4e, %.4e] | %.3f |\n', ...
    numel(mc.genieBer), mcG.ber, mcG.berCi(1), mcG.berCi(2), 50*diff(mcG.berCi)/mcG.ber, mcG.fer, ...
    mcT.ber, mcT.berCi(1), mcT.berCi(2), mean(mc.callSec));
fprintf('| Stratified | %d | %.4e [%.4e, %.4e] | +/-%.1f%% | %.4e | %.4e [%.4e, %.4e] | %.3f |\n', ...
    numel(st12.genieBer), stG.ber, stG.berCi(1), stG.berCi(2), 50*diff(stG.berCi)/stG.ber, stG.fer, ...
    stT.ber, stT.berCi(1), stT.berCi(2), mean(st12.callSec));

% 2) Local Genie slope at 17 / 18 / 19 dB
s17 = gather_label('qs_slope', 'snr_17dB');
s18 = gather_label('qs_filter', 'ma_sym_255');
s19 = gather_label('qs_slope', 'snr_19dB');
g17 = qs_strat_stats(s17.genieBer, s17.genieFer, s17.stratumIdx, s17.weights, 2000, 20267010);
g18 = qs_strat_stats(s18.genieBer, s18.genieFer, s18.stratumIdx, s18.weights, 2000, 20267011);
g19 = qs_strat_stats(s19.genieBer, s19.genieFer, s19.stratumIdx, s19.weights, 2000, 20267012);
snrsS = [17; 18; 19];
bersS = [g17.ber; g18.ber; g19.ber];
pFit = polyfit(snrsS, log10(bersS), 1);
slopeDecPerDb = pFit(1);
fprintf('\nLocal Genie slope (17/18/19 dB): %.4f dec/dB (Genie BER = [%.3e, %.3e, %.3e])\n', ...
    slopeDecPerDb, bersS(1), bersS(2), bersS(3));
fprintf('18 dB Genie BER 95%% CI: [%.4e, %.4e] (rel half-width +/-%.1f%%)\n', ...
    g18.berCi(1), g18.berCi(2), 50*diff(g18.berCi)/g18.ber);

% 3) Pilot filter sweep at 18 dB
maLens = [61, 127, 255, 383, 767];
filtCsv = fullfile(baseDir, 'p1_qs_filter_sweep.csv');
fid = fopen(filtCsv, 'w');
fprintf(fid, 'filter_label,L,half_win_syms,latency_ms,genie_ber,track_ber,track_ci_lo,track_ci_hi,ber_ratio,ratio_ci_lo,ratio_ci_hi,loss_db,loss_ci_lo,loss_ci_hi,track_fer,mean_call_sec\n');

fprintf('\n=== P1 Quasi-Static Pilot Filter Sweep at 18 dB ([2,7], 1:0.36, 210 paired stratified calls) ===\n');
fprintf('| Filter | D (syms) | Latency (ms) | Genie BER | Track BER [95%% CI] | Ratio [95%% CI] | Est. Loss (dB) [95%% CI] |\n');
fprintf('| --- | ---: | ---: | ---: | --- | --- | --- |\n');
for li = 1:numel(maLens)
    L = maLens(li);
    lbl = sprintf('ma_sym_%d', L);
    agg = gather_label('qs_filter', lbl);
    gSt = qs_strat_stats(agg.genieBer, agg.genieFer, agg.stratumIdx, agg.weights, 2000, 20267020);
    tSt = qs_strat_stats(agg.trackBer, agg.trackFer, agg.stratumIdx, agg.weights, 2000, 20267020);
    ratio = tSt.ber / gSt.ber;
    ratioBoot = tSt.bootBer ./ max(gSt.bootBer, eps);
    ratioCi = prctile(ratioBoot, [2.5, 97.5]);
    lossDb = log10(max(ratio, 1e-6)) / (-slopeDecPerDb);
    lossBoot = log10(max(ratioBoot, 1e-6)) / (-slopeDecPerDb);
    lossCi = prctile(lossBoot, [2.5, 97.5]);
    D = (L - 1) / 2;
    latMs = D / 19.2; % 19200 sym/s
    fprintf(fid, '%s,%d,%d,%.3f,%.6e,%.6e,%.6e,%.6e,%.4f,%.4f,%.4f,%.4f,%.4f,%.4f,%.6e,%.4f\n', ...
        lbl, L, D, latMs, gSt.ber, tSt.ber, tSt.berCi(1), tSt.berCi(2), ...
        ratio, ratioCi(1), ratioCi(2), lossDb, lossCi(1), lossCi(2), tSt.fer, mean(agg.callSec));
    fprintf('| %s | %d | %.2f | %.3e | %.3e [%.3e, %.3e] | %.3fx [%.3f, %.3f] | %+.3f [%+.3f, %+.3f] |\n', ...
        lbl, D, latMs, gSt.ber, tSt.ber, tSt.berCi(1), tSt.berCi(2), ...
        ratio, ratioCi(1), ratioCi(2), lossDb, lossCi(1), lossCi(2));
end
fclose(fid);
fprintf('\nSaved %s and %s\n', valCsv, filtCsv);
end
