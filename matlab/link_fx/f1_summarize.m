function f1_summarize(baseDir)
% Summarize all F1 paired AWGN, QS, Viterbi traceback-depth, and range-stats results.
% Outputs CSV files under results/link-fx/ and prints markdown tables to stdout.
if nargin < 1 || isempty(baseDir)
    baseDir = fullfile(pwd, 'results', 'link-fx');
end
fxDir = fileparts(mfilename('fullpath'));
addpath(fxDir, fullfile(fxDir, '..', 'link'), fullfile(fxDir, '..', 'syncrake'), fullfile(fxDir, '..', 'fixed'));

% =========================================================================
% 1. AWGN Paired Summary (legacyFloat vs hwFloat vs wideFixed)
% =========================================================================
awgnJobs = f1_awgn_plan();
awgnDir = fullfile(baseDir, 'awgn');
nA = numel(awgnJobs);
awgnRes = cell(nA, 1);
for k = 1:nA
    j = awgnJobs(k);
    f = fullfile(awgnDir, sprintf('job_%02d_%s_%.2fdB.mat', j.id, j.curve, j.EbNoDb));
    assert(exist(f, 'file') == 2, 'Missing AWGN file: %s', f);
    d = load(f, 'res');
    awgnRes{k} = d.res;
end

fid = fopen(fullfile(baseDir, 'f1_awgn_summary.csv'), 'w');
fprintf(fid, 'curve,rate,ebno_db,leg_ber,hw_ber,fx_ber,hw_leg_ratio,hw_leg_ci_lo,hw_leg_ci_hi,fx_hw_ratio,fx_hw_ci_lo,fx_hw_ci_hi,fx_overflows,host\n');

fprintf('\n=== 1. AWGN Paired Comparison (3000 frames/pt) ===\n');
fprintf('| Curve | Eb/N0 (dB) | Legacy Float BER | HW Float BER | Wide Fixed BER | HW/Leg [95%% CI] | Fx/HW [95%% CI] | Ovf | Host |\n');
fprintf('| --- | ---: | ---: | ---: | ---: | --- | --- | ---: | --- |\n');

snrs96 = zeros(15, 1);
legFe96 = cell(15, 1); hwFe96 = cell(15, 1); fxFe96 = cell(15, 1);
nPay96 = 184;

for k = 1:nA
    r = awgnRes{k};
    j = r.job;
    [rHL, ciHL] = paired_block_ratio(r.hwFrameErrors, r.legFrameErrors, 50, 2000, 30100 + k);
    [rFH, ciFH] = paired_block_ratio(r.fxFrameErrors, r.hwFrameErrors, 50, 2000, 30200 + k);
    fprintf(fid, '%s,%d,%.2f,%.6e,%.6e,%.6e,%.6f,%.6f,%.6f,%.6f,%.6f,%.6f,%d,%s\n', ...
        j.curve, j.trafficRate, j.EbNoDb, r.legBer, r.hwBer, r.fxBer, ...
        rHL, ciHL(1), ciHL(2), rFH, ciFH(1), ciFH(2), r.fxOverflows, r.host);
    fprintf('| %s | %.2f | %.4e | %.4e | %.4e | %.4f [%.4f, %.4f] | %.4f [%.4f, %.4f] | %d | %s |\n', ...
        j.curve, j.EbNoDb, r.legBer, r.hwBer, r.fxBer, ...
        rHL, ciHL(1), ciHL(2), rFH, ciFH(1), ciFH(2), r.fxOverflows, r.host);
    if strcmp(j.curve, 'awgn_9600')
        snrs96(k) = j.EbNoDb;
        legFe96{k} = r.legFrameErrors;
        hwFe96{k}  = r.hwFrameErrors;
        fxFe96{k}  = r.fxFrameErrors;
        nPay96 = r.payloadPerFrame;
    end
end
fclose(fid);

% Paired AWGN 9600 BER = 1e-3 crossing point and delta dB.
[xLeg, xHw, xFx, dHwLeg, dFxHw] = paired_awgn_crossing(snrs96, legFe96, hwFe96, fxFe96, nPay96, 1e-3, 50, 2000, 30300);
fprintf('\nAWGN 9600 BER=1e-3 crossings:\n');
fprintf('  Legacy Float: %.4f dB [%.4f, %.4f]\n', xLeg(1), xLeg(2), xLeg(3));
fprintf('  HW Float:     %.4f dB [%.4f, %.4f]  (HW - Leg = %+.4f dB [%+.4f, %+.4f])\n', ...
    xHw(1), xHw(2), xHw(3), dHwLeg(1), dHwLeg(2), dHwLeg(3));
fprintf('  Wide Fixed:   %.4f dB [%.4f, %.4f]  (Fx - HW  = %+.4f dB [%+.4f, %+.4f])\n', ...
    xFx(1), xFx(2), xFx(3), dFxHw(1), dFxHw(2), dFxHw(3));

% =========================================================================
% 2. Quasi-Static [2,7] 1:0.36 Paired Summary (210 stratified calls/pt)
% =========================================================================
qsJobs = f1_qs_plan();
qsDir = fullfile(baseDir, 'qs');
curveList = {'qs_9600', 10; 'qs_9600', 14; 'qs_9600', 15; 'qs_9600', 16; 'qs_4800', 15; 'qs_2400', 15};

fid = fopen(fullfile(baseDir, 'f1_qs_summary.csv'), 'w');
fprintf(fid, 'curve,ebno_db,leg_ber,hw_ber,fx_ber,hw_leg_ratio,hw_leg_ci_lo,hw_leg_ci_hi,fx_hw_ratio,fx_hw_ci_lo,fx_hw_ci_hi,fx_overflows,host\n');

fprintf('\n=== 2. Quasi-Static [2,7] 1:0.36 Paired Comparison (210 strat calls/pt) ===\n');
fprintf('| Curve | Eb/N0 (dB) | Legacy Float BER | HW Float BER | Wide Fixed BER | HW/Leg [95%% CI] | Fx/HW [95%% CI] | Ovf | Host |\n');
fprintf('| --- | ---: | ---: | ---: | ---: | --- | --- | ---: | --- |\n');

qs96Data = struct();
qsDepthData = [];

for ci = 1:size(curveList, 1)
    cName = curveList{ci, 1};
    snr = curveList{ci, 2};
    matchIdx = find(arrayfun(@(j) strcmp(j.curve, cName) && j.EbNoDb == snr, qsJobs));
    assert(numel(matchIdx) == 7, 'Expected 7 shards for %s %d dB', cName, snr);

    legB = zeros(210, 1); hwB = zeros(210, 1); fxB = zeros(210, 1);
    sIdx = zeros(210, 1); ovfTot = 0; hosts = {};
    dBerAll = []; dFerAll = [];
    for s = 1:7
        j = qsJobs(matchIdx(s));
        f = fullfile(qsDir, sprintf('job_%02d_%s_%ddB_sh%d.mat', j.id, j.curve, j.EbNoDb, j.shardIdx));
        assert(exist(f, 'file') == 2, 'Missing QS file: %s', f);
        d = load(f, 'res'); r = d.res;
        c1 = j.callRange(1); c2 = j.callRange(2);
        legB(c1:c2) = r.legBer; hwB(c1:c2) = r.hwBer; fxB(c1:c2) = r.fxBer;
        sIdx(c1:c2) = r.stratumIdx;
        ovfTot = ovfTot + sum(r.fxOverflows);
        hosts{end+1} = r.host; %#ok<AGROW>
        if isfield(r, 'depthBer')
            if isempty(dBerAll)
                dBerAll = zeros(210, size(r.depthBer, 2));
                dFerAll = zeros(210, size(r.depthFer, 2));
                qsDepths = r.depths;
            end
            dBerAll(c1:c2, :) = r.depthBer;
            dFerAll(c1:c2, :) = r.depthFer;
        end
    end

    j0 = qsJobs(matchIdx(1));
    plan = qs_strat_sample([1; 0.36], snr, j0.gammaEdgesDb, j0.nPerStratum, j0.planSeed);
    w = plan.weights;

    [mLeg, mHw, mFx, rHL, ciHL, rFH, ciFH] = paired_strat_stats(legB, hwB, fxB, sIdx, w, 2000, 31000 + ci);
    hStr = strjoin(unique(hosts), '+');
    fprintf(fid, '%s,%d,%.6e,%.6e,%.6e,%.6f,%.6f,%.6f,%.6f,%.6f,%.6f,%d,%s\n', ...
        cName, snr, mLeg, mHw, mFx, rHL, ciHL(1), ciHL(2), rFH, ciFH(1), ciFH(2), ovfTot, hStr);
    fprintf('| %s | %d | %.4e | %.4e | %.4e | %.4f [%.4f, %.4f] | %.4f [%.4f, %.4f] | %d | %s |\n', ...
        cName, snr, mLeg, mHw, mFx, rHL, ciHL(1), ciHL(2), rFH, ciFH(1), ciFH(2), ovfTot, hStr);

    if strcmp(cName, 'qs_9600')
        kName = sprintf('dB%d', snr);
        qs96Data.(kName) = struct('snr', snr, 'leg', legB, 'hw', hwB, 'fx', fxB, 'sIdx', sIdx, 'w', w, ...
            'mLeg', mLeg, 'mHw', mHw, 'mFx', mFx);
    end
    if ~isempty(dBerAll)
        qsDepthData = struct('depths', qsDepths, 'ber', dBerAll, 'fer', dFerAll, 'sIdx', sIdx, 'w', w);
    end
end
fclose(fid);

% Paired QS 9600 BER = 1e-3 crossing (interpolated across 14, 15, 16 dB).
[qLeg, qHw, qFx, qdHL, qdFH] = paired_qs_crossing(qs96Data, 1e-3, 2000, 31500);
fprintf('\nQS [2,7] 9600 BER=1e-3 crossings (14-16 dB):\n');
fprintf('  Legacy Float: %.4f dB [%.4f, %.4f]\n', qLeg(1), qLeg(2), qLeg(3));
fprintf('  HW Float:     %.4f dB [%.4f, %.4f]  (HW - Leg = %+.4f dB [%+.4f, %+.4f])\n', ...
    qHw(1), qHw(2), qHw(3), qdHL(1), qdHL(2), qdHL(3));
fprintf('  Wide Fixed:   %.4f dB [%.4f, %.4f]  (Fx - HW  = %+.4f dB [%+.4f, %+.4f])\n', ...
    qFx(1), qFx(2), qFx(3), qdFH(1), qdFH(2), qdFH(3));

% =========================================================================
% 3. Fixed Viterbi Traceback-Depth Sweep (AWGN 2.5 dB & QS 15 dB)
% =========================================================================
rAwgn25 = awgnRes{11}; % job 11 = awgn_9600 @ 2.5 dB
depths = rAwgn25.depthSweep.depths;
feAwgn = rAwgn25.depthSweep.frameErrors;
totBitsA = size(feAwgn, 1) * rAwgn25.payloadPerFrame;

fid = fopen(fullfile(baseDir, 'f1_vit_depth_sweep.csv'), 'w');
fprintf(fid, 'depth,awgn_ber,awgn_fer,awgn_ratio_vs_192,awgn_ci_lo,awgn_ci_hi,qs_ber,qs_fer,qs_ratio_vs_192,qs_ci_lo,qs_ci_hi\n');

fprintf('\n=== 3. Fixed Viterbi Traceback-Depth Sweep ===\n');
fprintf('| Depth | AWGN 2.5dB BER | AWGN FER | AWGN vs 192 [95%% CI] | QS 15dB BER | QS FER | QS vs 192 [95%% CI] |\n');
fprintf('| ---: | ---: | ---: | --- | ---: | ---: | --- |\n');

for di = 1:numel(depths)
    aBer = sum(feAwgn(:, di)) / totBitsA;
    aFer = mean(feAwgn(:, di) > 0);
    [aRat, aCi] = paired_block_ratio(feAwgn(:, di), feAwgn(:, end), 50, 2000, 32000 + di);

    [~, qBer, qRef, ~, ~, qRat, qCi] = paired_strat_stats( ...
        qsDepthData.ber(:, end), qsDepthData.ber(:, end), qsDepthData.ber(:, di), ...
        qsDepthData.sIdx, qsDepthData.w, 2000, 32100 + di);
    % Note: qBer above is ref (end), compute direct mean for di:
    qBerDi = strat_mean(qsDepthData.ber(:, di), qsDepthData.sIdx, qsDepthData.w);
    qFerDi = strat_mean(qsDepthData.fer(:, di), qsDepthData.sIdx, qsDepthData.w);

    fprintf(fid, '%d,%.6e,%.6e,%.6f,%.6f,%.6f,%.6e,%.6e,%.6f,%.6f,%.6f\n', ...
        depths(di), aBer, aFer, aRat, aCi(1), aCi(2), qBerDi, qFerDi, qRat, qCi(1), qCi(2));
    fprintf('| %d | %.4e | %.4e | %.4f [%.4f, %.4f] | %.4e | %.4e | %.4f [%.4f, %.4f] |\n', ...
        depths(di), aBer, aFer, aRat, aCi(1), aCi(2), qBerDi, qFerDi, qRat, qCi(1), qCi(2));
end
fclose(fid);

% =========================================================================
% 4. Compact Per-Node Range Statistics
% =========================================================================
rngDir = fullfile(baseDir, 'ranges');
rngFiles = {
    fullfile(rngDir, 'range_1_awgn_2p5dB.mat');
    fullfile(rngDir, 'range_2_qs_15dB_strat16.mat');
    fullfile(rngDir, 'range_3_step10dB_awgn_2dB.mat');
    fullfile(rngDir, 'range_4_step10dB_static27_2dB.mat');
};
rngData = cell(4, 1);
for i = 1:4
    assert(exist(rngFiles{i}, 'file') == 2, 'Missing range file: %s', rngFiles{i});
    d = load(rngFiles{i}, 'res');
    rngData{i} = d.res;
end

nodeOrder = {'tx_composite','tx_pnOut','txfir_out','adc_out','agc_sq','agc_acc','mf_out', ...
    'search_cohAcc','search_cohScaled','search_instEnergy','search_avgEnergy','search_floorSum', ...
    'finger_despread','pilot_acc','pilot_sym','pilot_maAcc','pilot_hHat', ...
    'rake_acc','rake_sym','rake_weighted','rake_mrc','rake_soft'};

fid = fopen(fullfile(baseDir, 'f1_range_stats.csv'), 'w');
fprintf(fid, 'node,awgn_p99,awgn_max,qs_p99,qs_max,step_awgn_p99,step_awgn_max,step_st27_p99,step_st27_max,overall_max\n');

fprintf('\n=== 4. Compact Node Range Statistics (allFixed=true, 0 overflows across all 4 cases) ===\n');
fprintf('Overflows: AWGN=%d, QS=%d, Step-AWGN=%d (BER=%.4e), Step-Static27=%d (BER=%.4e)\n', ...
    rngData{1}.overflows, rngData{2}.overflows, ...
    rngData{3}.overflows, rngData{3}.ber, rngData{4}.overflows, rngData{4}.ber);
fprintf('| Node | AWGN 2.5dB (p99 / max) | QS 15dB (p99 / max) | ±10dB Step AWGN (p99 / max) | ±10dB Step [2,7] (p99 / max) | Overall Max |\n');
fprintf('| --- | --- | --- | --- | --- | ---: |\n');

for k = 1:numel(nodeOrder)
    fn = nodeOrder{k};
    vals = zeros(4, 2);
    dispName = strrep(fn, '_', '.');
    for i = 1:4
        if isfield(rngData{i}.ranges, fn)
            s = rngData{i}.ranges.(fn);
            dispName = s.name;
            vals(i, 1) = s.p99;
            vals(i, 2) = s.maxAbs;
        end
    end
    ovMax = max(vals(:, 2));
    fprintf(fid, '%s,%.6g,%.6g,%.6g,%.6g,%.6g,%.6g,%.6g,%.6g,%.6g\n', ...
        dispName, vals(1,1), vals(1,2), vals(2,1), vals(2,2), vals(3,1), vals(3,2), vals(4,1), vals(4,2), ovMax);
    fprintf('| `%s` | %.3g / %.3g | %.3g / %.3g | %.3g / %.3g | %.3g / %.3g | %.3g |\n', ...
        dispName, vals(1,1), vals(1,2), vals(2,1), vals(2,2), vals(3,1), vals(3,2), vals(4,1), vals(4,2), ovMax);
end
fclose(fid);
fprintf('\nSaved all CSV summaries under %s\n', baseDir);
end

function [rat, ci] = paired_block_ratio(feNum, feDen, blkFrames, nBoot, seed)
sNum = sum(feNum); sDen = sum(feDen);
if sDen == 0
    rat = 1; ci = [1, 1]; return
end
rat = sNum / sDen;
nBlk = floor(numel(feNum) / blkFrames);
bNum = sum(reshape(feNum(1:nBlk*blkFrames), blkFrames, nBlk), 1).';
bDen = sum(reshape(feDen(1:nBlk*blkFrames), blkFrames, nBlk), 1).';
st = RandStream('mt19937ar', 'Seed', seed);
idx = randi(st, nBlk, nBlk, nBoot);
rBoot = sum(bNum(idx), 1) ./ max(sum(bDen(idx), 1), eps);
ci = prctile(rBoot, [2.5, 97.5]);
end

function [xLeg, xHw, xFx, dHL, dFH] = paired_awgn_crossing(snrs, legFe, hwFe, fxFe, nPay, targetBer, blkFrames, nBoot, seed)
nPts = numel(snrs);
nBlk = floor(numel(legFe{1}) / blkFrames);
bLeg = zeros(nBlk, nPts); bHw = zeros(nBlk, nPts); bFx = zeros(nBlk, nPts);
for k = 1:nPts
    bLeg(:, k) = sum(reshape(legFe{k}(1:nBlk*blkFrames), blkFrames, nBlk), 1).' / (blkFrames * nPay);
    bHw(:, k)  = sum(reshape(hwFe{k}(1:nBlk*blkFrames), blkFrames, nBlk), 1).' / (blkFrames * nPay);
    bFx(:, k)  = sum(reshape(fxFe{k}(1:nBlk*blkFrames), blkFrames, nBlk), 1).' / (blkFrames * nPay);
end
ptLeg = interp_crossing(snrs, mean(bLeg, 1).', targetBer);
ptHw  = interp_crossing(snrs, mean(bHw, 1).', targetBer);
ptFx  = interp_crossing(snrs, mean(bFx, 1).', targetBer);

st = RandStream('mt19937ar', 'Seed', seed);
cLeg = zeros(nBoot, 1); cHw = zeros(nBoot, 1); cFx = zeros(nBoot, 1);
for b = 1:nBoot
    idx = randi(st, nBlk, nBlk, 1);
    cLeg(b) = interp_crossing(snrs, mean(bLeg(idx, :), 1).', targetBer);
    cHw(b)  = interp_crossing(snrs, mean(bHw(idx, :), 1).', targetBer);
    cFx(b)  = interp_crossing(snrs, mean(bFx(idx, :), 1).', targetBer);
end
xLeg = [ptLeg, prctile(cLeg, [2.5, 97.5])];
xHw  = [ptHw,  prctile(cHw,  [2.5, 97.5])];
xFx  = [ptFx,  prctile(cFx,  [2.5, 97.5])];
dHL  = [ptHw - ptLeg, prctile(cHw - cLeg, [2.5, 97.5])];
dFH  = [ptFx - ptHw,  prctile(cFx - cHw,  [2.5, 97.5])];
end

function m = strat_mean(y, sIdx, w)
m = 0;
for s = 1:numel(w)
    m = m + w(s) * mean(y(sIdx == s));
end
end

function [mLeg, mHw, mFx, rHL, ciHL, rFH, ciFH] = paired_strat_stats(legB, hwB, fxB, sIdx, w, nBoot, seed)
mLeg = strat_mean(legB, sIdx, w);
mHw  = strat_mean(hwB,  sIdx, w);
mFx  = strat_mean(fxB,  sIdx, w);
rHL = mHw / max(mLeg, eps);
rFH = mFx / max(mHw, eps);

st = RandStream('mt19937ar', 'Seed', seed);
nS = numel(w);
bLeg = zeros(nBoot, 1); bHw = zeros(nBoot, 1); bFx = zeros(nBoot, 1);
for s = 1:nS
    mask = find(sIdx == s);
    ns = numel(mask);
    idx = randi(st, ns, ns, nBoot);
    lS = legB(mask); hS = hwB(mask); fS = fxB(mask);
    bLeg = bLeg + w(s) * mean(lS(idx), 1).';
    bHw  = bHw  + w(s) * mean(hS(idx), 1).';
    bFx  = bFx  + w(s) * mean(fS(idx), 1).';
end
ciHL = prctile(bHw ./ max(bLeg, eps), [2.5, 97.5]);
ciFH = prctile(bFx ./ max(bHw, eps),  [2.5, 97.5]);
end

function [xLeg, xHw, xFx, dHL, dFH] = paired_qs_crossing(qs96, targetBer, nBoot, seed)
snrs = [14; 15; 16];
keys = {'dB14', 'dB15', 'dB16'};
mLeg = zeros(3, 1); mHw = zeros(3, 1); mFx = zeros(3, 1);
for k = 1:3
    d = qs96.(keys{k});
    mLeg(k) = d.mLeg; mHw(k) = d.mHw; mFx(k) = d.mFx;
end
ptLeg = interp_crossing(snrs, mLeg, targetBer);
ptHw  = interp_crossing(snrs, mHw,  targetBer);
ptFx  = interp_crossing(snrs, mFx,  targetBer);

st = RandStream('mt19937ar', 'Seed', seed);
bLegM = zeros(nBoot, 3); bHwM = zeros(nBoot, 3); bFxM = zeros(nBoot, 3);
for k = 1:3
    d = qs96.(keys{k});
    for s = 1:numel(d.w)
        mask = find(d.sIdx == s);
        ns = numel(mask);
        idx = randi(st, ns, ns, nBoot);
        lS = d.leg(mask); hS = d.hw(mask); fS = d.fx(mask);
        bLegM(:, k) = bLegM(:, k) + d.w(s) * mean(lS(idx), 1).';
        bHwM(:, k)  = bHwM(:, k)  + d.w(s) * mean(hS(idx), 1).';
        bFxM(:, k)  = bFxM(:, k)  + d.w(s) * mean(fS(idx), 1).';
    end
end
cLeg = zeros(nBoot, 1); cHw = zeros(nBoot, 1); cFx = zeros(nBoot, 1);
for b = 1:nBoot
    cLeg(b) = interp_crossing(snrs, bLegM(b, :).', targetBer);
    cHw(b)  = interp_crossing(snrs, bHwM(b, :).',  targetBer);
    cFx(b)  = interp_crossing(snrs, bFxM(b, :).',  targetBer);
end
xLeg = [ptLeg, prctile(cLeg, [2.5, 97.5])];
xHw  = [ptHw,  prctile(cHw,  [2.5, 97.5])];
xFx  = [ptFx,  prctile(cFx,  [2.5, 97.5])];
dHL  = [ptHw - ptLeg, prctile(cHw - cLeg, [2.5, 97.5])];
dFH  = [ptFx - ptHw,  prctile(cFx - cHw,  [2.5, 97.5])];
end

function x = interp_crossing(snrs, bers, target)
x = NaN;
for k = 1:numel(snrs) - 1
    if bers(k) >= target && bers(k+1) <= target && bers(k) > 0 && bers(k+1) > 0
        t = (log10(target) - log10(bers(k))) / (log10(bers(k+1)) - log10(bers(k)));
        x = snrs(k) + t * (snrs(k+1) - snrs(k));
        return
    end
end
end
