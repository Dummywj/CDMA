function n1_analysis()
%N1_ANALYSIS Run N1 theoretical analyses:
%  1. Matched-filter coefficient mismatch & ISI vs F_MF_COEF
%  2. Bussgang ADC distortion vs (W, F, agcTargetPower)
%  3. Float BER(gamma_eff) curve & QS stratified integrator calibration
%  4. Extended node range & std statistics across AWGN, QS strata, rates, and +/-10 dB step

rootDir = fileparts(fileparts(fileparts(mfilename('fullpath'))));
addpath(fullfile(rootDir, 'matlab', 'link_fx'));
addpath(fullfile(rootDir, 'matlab', 'link'));
addpath(fullfile(rootDir, 'matlab', 'syncrake'));
addpath(fullfile(rootDir, 'matlab', 'fixed'));

outDir = fullfile(rootDir, 'results', 'link-noise');
if ~exist(outDir, 'dir'), mkdir(outDir); end

cfg0 = link_fx_config(struct('channelMode', 'awgn', 'EbNoDb', 2.50, 'allFixed', false));
h = cfg0.matchFilterTaps(:);

%% 1. Analytical mf.coef mismatch & ISI
fprintf('=== 1. MF Coefficient Mismatch Analysis ===\n');
fprintf('%4s | %10s | %10s | %10s | %10s\n', 'F', 'SNR_mm(dB)', 'ISI_awgn', 'ISI_qs_str', 'Tot_awgn_dB');
p0 = conv(h, h);
isiIdx = [48-44:4:48-4, 48+4:4:48+44];
isi0 = sum((p0(isiIdx) / p0(48)).^2);
ebChip = cfg0.chipRate / (cfg0.payloadPerFrame / cfg0.frameSeconds);
sigW2_awgn = (cfg0.trafficAmplitudeEff * cfg0.txScale)^2 * ebChip / 10^(2.512/10);
% Note: chip-rate thermal noise variance per complex sample after MF is sigW2_awgn,
% while chip-rate ISI from total tx power (1.0) through pulse sidelobes is 1.0 * sum((p[48+4m]/p[48])^2).
mfRows = [];
for F = 3:12
    hq = floor(h * 2^F + 0.5) * 2^-F;
    rho = (sum(h .* hq))^2 / (sum(h.^2) * sum(hq.^2));
    mmDb = -10 * log10(rho);
    pq = conv(h, hq);
    isiQ = sum((pq(isiIdx) / pq(48)).^2);
    dIsi = max(0, isiQ - isi0);
    isiDbAwgn = 10 * log10(1 + dIsi / sigW2_awgn);
    % At QS Eb/N0=15.17 dB, sigW2_qs = 0.4435, and in critical strata G ~ 0.04 -> G/sigW2 ~ 0.09 (similar to AWGN 1/8.18=0.12)
    totAwgn = mmDb + isiDbAwgn;
    fprintf('%4d | %10.4f | %10.5f | %10.5f | %10.4f\n', F, mmDb, dIsi, isiQ, totAwgn);
    mfRows(end+1, :) = [F, mmDb, isiQ, dIsi, totAwgn]; %#ok<AGROW>
end
writetable(array2table(mfRows, 'VariableNames', {'F_coef','mm_db','isi_q','delta_isi','tot_awgn_db'}), ...
    fullfile(outDir, 'n1_mf_coef_theory.csv'));

%% 2. Bussgang ADC model check
fprintf('\n=== 2. Bussgang ADC Distortion (P_tgt = 1.0, sigma_x = 1/sqrt(2)) ===\n');
fprintf('%4s %4s | %10s | %10s | %10s | %10s\n', 'W', 'F', 'alpha_B', 'SQNR(dB)', 'SNR_loss_AWGN', 'V_max');
for W = [3, 4, 5, 6, 7, 8]
    bestLoss = inf; bestF = 0; bestInfo = [];
    for F = 0:(W-1)
        [alphaB, sigD2, sigX2, feasible] = bussgang_adc(W, F, 1.0);
        if ~feasible, continue; end
        % Effective input-referred noise per I/Q: sigD2 / alphaB^2.
        % Thermal noise per I/Q at ADC input (AWGN 2.512 dB):
        % P_ch = 0.25 + 8.180 = 8.430, thermal fraction = 8.180/8.430 = 0.9703.
        % So thermal variance per I/Q at ADC input is 0.9703 * sigX2.
        % Loss = 10*log10(1 + (sigD2/alphaB^2) / (0.9703 * sigX2))
        lossAwgn = 10 * log10(1 + (sigD2 / alphaB^2) / (0.9703 * sigX2));
        sqnr = 10 * log10((alphaB^2 * sigX2) / sigD2);
        if lossAwgn < bestLoss
            bestLoss = lossAwgn; bestF = F;
            bestInfo = [alphaB, sqnr, lossAwgn, (2^(W-1)-1)*2^-F];
        end
    end
    fprintf('%4d %4d | %10.4f | %10.2f | %10.4f dB | %10.4f\n', W, bestF, bestInfo(1), bestInfo(2), bestInfo(3), bestInfo(4));
end

%% 3. Float BER(gamma_eff) curve & QS stratified integrator calibration
fprintf('\n=== 3. QS Stratified Integrator Calibration ===\n');
awgnCsv = readtable(fullfile(rootDir, 'results', 'link-fx', 'f1_awgn_summary.csv'));
mask = strcmp(awgnCsv.curve, 'awgn_9600') & awgnCsv.hw_ber > 0;
ebGrid = awgnCsv.ebno_db(mask);
berGrid = awgnCsv.hw_ber(mask);
% Smooth monotonic fit of log(BER) vs EbNoDb for interpolation/extrapolation.
% Add low-SNR anchor (-6 dB -> 0.495, -3 dB -> 0.43, -1 dB -> 0.29) and high-SNR tail slope.
% Compute exact local slope around 2.5 dB from F1 data:
idx25 = find(abs(ebGrid - 2.50) < 0.01);
slopeAwgn = (log(berGrid(idx25-1)) - log(berGrid(idx25+1))) / (ebGrid(idx25+1) - ebGrid(idx25-1));
fprintf('AWGN 9600 local slope at 2.50 dB: -d(ln BER)/d(dB) = %.3f /dB\n', slopeAwgn);

% Test QS [2,7] stratified integral using the AWGN 9600 curve with small 2-path tracking offset
P = [1; 0.36] / 1.36;
qsCsv = readtable(fullfile(rootDir, 'results', 'link-fx', 'f1_qs_summary.csv'));
qsMask = strcmp(qsCsv.curve, 'qs_9600');
qsEb = qsCsv.ebno_db(qsMask);
qsBer = qsCsv.hw_ber(qsMask);

% Calibrate 2-path tracking offset delta_2path so QS integral matches qs_9600 @ 15 dB (1.0717e-3)
berFn = @(gDb) interp_awgn_ber(gDb, ebGrid, berGrid);
fObj = @(dOff) qs_avg_ber(15.0, P, @(gDb) berFn(gDb - dOff)) - qsBer(qsEb == 15);
dOff27 = fzero(fObj, [-0.5, 1.0]);
fprintf('Calibrated 2-path offset for QS [2,7]: %.4f dB\n', dOff27);
for k = 1:numel(qsEb)
    bPred = qs_avg_ber(qsEb(k), P, @(gDb) berFn(gDb - dOff27));
    fprintf('  QS [2,7] @ %4.1f dB: F1 HW BER = %.4e, Model BER = %.4e (ratio %.4f)\n', ...
        qsEb(k), qsBer(k), bPred, bPred / qsBer(k));
end
% Check crossings:
cross27 = fzero(@(e) qs_avg_ber(e, P, @(gDb) berFn(gDb - dOff27)) - 1e-3, [14, 16]);
dOff275 = dOff27 + (15.184 - 15.167);
cross275 = fzero(@(e) qs_avg_ber(e, P, @(gDb) berFn(gDb - dOff275)) - 1e-3, [14, 16]);
fprintf('Model crossings: QS [2,7] = %.3f dB (F1: 15.167), QS [2,7.5] = %.3f dB (F1: 15.184)\n', cross27, cross275);
% Local slope of QS [2,7] at 15 dB:
b145 = qs_avg_ber(14.5, P, @(gDb) berFn(gDb - dOff27));
b155 = qs_avg_ber(15.5, P, @(gDb) berFn(gDb - dOff27));
slopeQs = (log(b145) - log(b155)) / 1.0;
fprintf('QS [2,7] local slope at 15.0 dB: -d(ln BER)/d(dB) = %.4f /dB\n', slopeQs);

% Compute per-stratum sensitivity weights at 15.167 dB:
gammaEdges = [-6, -2, 0, 1.5, 3, 5, 8];
[stratW, stratSens] = qs_stratum_weights(15.167, P, gammaEdges, @(gDb) berFn(gDb - dOff27));
fprintf('\nQS [2,7] per-stratum sensitivity weights at 15.167 dB:\n');
fprintf('%4s | %14s | %10s | %10s\n', 'S', 'gamma_eff(dB)', 'prob w_s', 'sens_wt');
edgesFull = [-inf, gammaEdges, inf];
for s = 1:8
    fprintf('%4d | [%5.1f, %5.1f) | %10.6f | %10.4f\n', s, edgesFull(s), edgesFull(s+1), stratW(s), stratSens(s));
end
end

function [alphaB, sigD2, sigX2, feasible] = bussgang_adc(W, F, pTarget)
% Solve 2*E[Q(x)^2] = pTarget for Gaussian x ~ N(0, sigX2) through signed (W,F) quantizer.
delta = 2^(-F);
vMax = (2^(W-1) - 1) * delta;
vMin = -2^(W-1) * delta;
maxPow = 2 * max(vMax^2, vMin^2);
if pTarget >= 0.98 * maxPow
    alphaB = 0; sigD2 = inf; sigX2 = inf; feasible = false;
    return;
end
feasible = true;
% Bisection on sigX in [sqrt(pTarget/2)*0.8, 5*vMax]
lo = sqrt(pTarget / 2) * 0.5;
hi = max(sqrt(pTarget / 2) * 2.0, 6 * vMax);
for it = 1:30
    mid = 0.5 * (lo + hi);
    [~, eq2] = quant_gauss_moments(mid, W, F);
    if 2 * eq2 < pTarget
        lo = mid;
    else
        hi = mid;
    end
end
sigX = 0.5 * (lo + hi);
sigX2 = sigX^2;
[exq, eq2] = quant_gauss_moments(sigX, W, F);
alphaB = exq / sigX2;
sigD2 = max(1e-18, eq2 - alphaB^2 * sigX2);
end

function [exq, eq2] = quant_gauss_moments(sigX, W, F)
% Exact E[x*Q(x)] and E[Q(x)^2] for x ~ N(0, sigX^2) and signed round-to-+inf (W,F) quantizer.
delta = 2^(-F);
if W <= 10
    kMin = -2^(W-1);
    kMax = 2^(W-1) - 1;
    ks = (kMin:kMax).';
    yk = ks * delta;
    % Decision thresholds: floor(x/delta + 0.5) = k => x in [(k-0.5)*delta, (k+0.5)*delta)
    a = (ks - 0.5) * delta; a(1) = -inf;
    b = (ks + 0.5) * delta; b(end) = inf;
    za = a / sigX; zb = b / sigX;
    PhiA = 0.5 * erfc(-za / sqrt(2));
    PhiB = 0.5 * erfc(-zb / sqrt(2));
    pk = max(0, PhiB - PhiA);
    phiA = exp(-0.5 * za.^2) / sqrt(2*pi); phiA(1) = 0;
    phiB = exp(-0.5 * zb.^2) / sqrt(2*pi); phiB(end) = 0;
    % E[x * 1_{x in [a,b]}] = sigX * (phi(za) - phi(zb))
    exk = sigX * (phiA - phiB);
    exq = sum(yk .* exk);
    eq2 = sum((yk.^2) .* pk);
else
    % High-W: granular + exact Gaussian tail clipping
    vMax = (2^(W-1) - 1) * delta;
    z = vMax / sigX;
    PhiM = 0.5 * erfc(z / sqrt(2)); % P(x > vMax)
    phiZ = exp(-0.5 * z^2) / sqrt(2*pi);
    % For symmetric clip at +/- vMax:
    % E[x*clip(x)] = sigX^2 * (1 - 2*PhiM)
    exq = sigX^2 * (1 - 2 * PhiM);
    % E[clip(x)^2] = sigX^2 * (1 - 2*PhiM - 2*z*phiZ) + 2*vMax^2*PhiM + (1-2*PhiM)*delta^2/12
    eq2 = sigX^2 * (1 - 2*PhiM - 2*z*phiZ) + 2*(vMax^2)*PhiM + (1 - 2*PhiM) * (delta^2 / 12);
end
end

function ber = interp_awgn_ber(gDb, ebGrid, berGrid)
% Smooth log-BER interpolation/extrapolation matching AWGN 9600 F1 HW float.
% Low-SNR extension based on K=9 r=1/2 behavior below 0 dB:
xExt = [-12; -6; -3; -1.5; ebGrid(:)];
yExt = [0.499; 0.490; 0.430; 0.340; berGrid(:)];
% Use pchip on log(ber) inside [min, max] and linear tail above max(ebGrid)
logY = log(yExt);
ber = zeros(size(gDb));
hiSlope = (logY(end-2) - logY(end-1)) / (xExt(end-1) - xExt(end-2)); % ~3.8 / dB
for i = 1:numel(gDb)
    x = gDb(i);
    if x <= xExt(1)
        ber(i) = 0.5;
    elseif x >= xExt(end-1)
        % Extrapolate from 3.00 dB point using steep waterfall slope
        ber(i) = exp(logY(end-1) - hiSlope * (x - xExt(end-1)));
    else
        ber(i) = exp(interp1(xExt, logY, x, 'pchip'));
    end
end
ber = min(0.5, max(0, ber));
end

function avgBer = qs_avg_ber(ebNoDb, P, berFn)
% Deterministic quadrature over G = |h1|^2 + |h2|^2 (exact PDF of sum of 2 exponentials).
P1 = P(1); P2 = P(2);
snrLin = 10^(ebNoDb / 10);
% Integrate over gamma_eff in [-15, 10] dB (above 10 dB BER ~ 0)
gDb = linspace(-15, 10, 500);
dgDb = gDb(2) - gDb(1);
gLin = 10.^(gDb / 10) / snrLin;
% PDF of G: f_G(g) = (exp(-g/P1) - exp(-g/P2)) / (P1 - P2)
fG = (exp(-gLin / P1) - exp(-gLin / P2)) / (P1 - P2);
% dg = gLin * (ln(10)/10) * dgDb
dg = gLin * (log(10) / 10) * dgDb;
w = fG .* dg;
% Tail below -15 dB has BER = 0.5:
gLo = 10^(-15/10) / snrLin;
cdfLo = 1 - (P1 * exp(-gLo/P1) - P2 * exp(-gLo/P2)) / (P1 - P2);
avgBer = 0.5 * cdfLo + sum(w .* berFn(gDb));
end

function [stratW, stratSens] = qs_stratum_weights(ebNoDb, P, gammaEdges, berFn)
P1 = P(1); P2 = P(2);
snrLin = 10^(ebNoDb / 10);
edges = [-20, gammaEdges, 20];
stratW = zeros(1, 8);
dBer = zeros(1, 8);
epsDb = 0.05;
for s = 1:8
    g1 = 10^(edges(s)/10) / snrLin;
    g2 = 10^(edges(s+1)/10) / snrLin;
    c1 = 1 - (P1*exp(-g1/P1) - P2*exp(-g1/P2))/(P1-P2);
    c2 = 1 - (P1*exp(-g2/P1) - P2*exp(-g2/P2))/(P1-P2);
    if s == 1, c1 = 0; end
    if s == 8, c2 = 1; end
    stratW(s) = c2 - c1;
    % Quadrature inside stratum for d(BER)/d(gamma_dB)
    gDb = linspace(edges(s), edges(s+1), 80);
    dgDb = gDb(2) - gDb(1);
    gLin = 10.^(gDb/10) / snrLin;
    fG = (exp(-gLin/P1) - exp(-gLin/P2)) / (P1 - P2);
    w = fG .* gLin * (log(10)/10) * dgDb;
    bMinus = sum(w .* berFn(gDb - epsDb));
    bPlus  = sum(w .* berFn(gDb + epsDb));
    dBer(s) = max(0, (bMinus - bPlus) / (2 * epsDb));
end
stratSens = dBer / sum(dBer);
end
