function plan = qs_strat_sample(pathPowers, EbNoDb, gammaEdgesDb, nPerStratum, seed)
% Generate stratified quasi-static 2-path Rayleigh channel draws (h1, h2).
% Strata partition total channel gain G = |h1|^2 + |h2|^2 by instantaneous
% effective SNR gamma_eff = G * 10^(EbNoDb/10) using gammaEdgesDb.
% Within each stratum s, (h1, h2) is drawn from the exact conditional
% CN(0, P1) x CN(0, P2) distribution given G in [g_lo, g_hi), so the
% weighted estimator sum_s w_s * mean(Y_s) is strictly unbiased.

if nargin < 3 || isempty(gammaEdgesDb)
    gammaEdgesDb = [-6, -2, 0, 1.5, 3, 5, 8];
end
if nargin < 4 || isempty(nPerStratum)
    nPerStratum = [20, 25, 30, 35, 35, 30, 20, 15];
end
if nargin < 5 || isempty(seed)
    seed = 20266001;
end

P = pathPowers(:);
assert(numel(P) == 2 && all(P > 0), 'pathPowers must have 2 positive elements.');
P = P / sum(P);
P1 = P(1); P2 = P(2);

gammaEdgesDb = sort(gammaEdgesDb(:).');
nStrata = numel(gammaEdgesDb) + 1;
assert(numel(nPerStratum) == nStrata, 'nPerStratum must have numel(gammaEdgesDb)+1 entries.');

snrLin = 10^(EbNoDb / 10);
gEdges = [0, 10.^(gammaEdgesDb / 10) / snrLin, inf];

cdfEdges = zeros(1, nStrata + 1);
cdfEdges(1) = 0;
cdfEdges(end) = 1;
for k = 2:nStrata
    cdfEdges(k) = cdf_sum_exp(gEdges(k), P1, P2);
end
weights = diff(cdfEdges);

stream = RandStream('mt19937ar', 'Seed', seed);
totalCalls = sum(nPerStratum);
hCalls = complex(zeros(totalCalls, 2));
stratumIdx = zeros(totalCalls, 1);

pos = 0;
for s = 1:nStrata
    ns = nPerStratum(s);
    uLo = cdfEdges(s);
    uHi = cdfEdges(s + 1);
    for i = 1:ns
        pos = pos + 1;
        stratumIdx(pos) = s;
        if uHi <= uLo
            g = gEdges(s);
        else
            u = uLo + (uHi - uLo) * rand(stream);
            g = inv_cdf_sum_exp(u, P1, P2, gEdges(s), gEdges(s + 1));
        end
        [g1, g2] = sample_split_given_sum(g, P1, P2, rand(stream));
        th = 2 * pi * rand(stream, 1, 2);
        hCalls(pos, 1) = sqrt(g1) * exp(1j * th(1));
        hCalls(pos, 2) = sqrt(g2) * exp(1j * th(2));
    end
end

plan = struct();
plan.pathPowers = P.';
plan.EbNoDb = EbNoDb;
plan.gammaEdgesDb = gammaEdgesDb;
plan.gEdges = gEdges;
plan.cdfEdges = cdfEdges;
plan.weights = weights;
plan.nPerStratum = nPerStratum(:).';
plan.totalCalls = totalCalls;
plan.stratumIdx = stratumIdx;
plan.hCalls = hCalls;
end

function F = cdf_sum_exp(g, P1, P2)
if g <= 0
    F = 0;
    return
elseif isinf(g)
    F = 1;
    return
end
if abs(P1 - P2) < 1e-12
    F = gammainc(g / P1, 2, 'lower');
    return
end
pMin = min(P1, P2);
if g / pMin < 1e-3
    % Cancellation-free series for small g
    a = 1 / P1; b = 1 / P2;
    F = 0;
    for m = 2:7
        % sum_{j=0}^{m-2} a^j b^{m-2-j}
        s = 0;
        for j = 0:(m - 2)
            s = s + (a^j) * (b^(m - 2 - j));
        end
        F = F + ((-1)^m) * (g^m / factorial(m)) * s / (P1 * P2);
    end
    F = max(0, min(1, F));
else
    F = 1 - (P1 * exp(-g / P1) - P2 * exp(-g / P2)) / (P1 - P2);
    F = max(0, min(1, F));
end
end

function g = inv_cdf_sum_exp(u, P1, P2, gLo, gHi)
if isinf(gHi)
    gHi = max(1.0, -2 * max(P1, P2) * log(max(1 - u, 1e-300)));
    while cdf_sum_exp(gHi, P1, P2) < u
        gHi = 2 * gHi;
    end
end
lo = gLo; hi = gHi;
for it = 1:64
    mid = 0.5 * (lo + hi);
    if cdf_sum_exp(mid, P1, P2) < u
        lo = mid;
    else
        hi = mid;
    end
end
g = 0.5 * (lo + hi);
end

function [g1, g2] = sample_split_given_sum(g, P1, P2, v)
% Draw g1 | (g1 + g2 = g) for independent Exp(P1) and Exp(P2).
if g <= 0
    g1 = 0; g2 = 0;
    return
end
lam = 1 / P1 - 1 / P2;
if abs(lam * g) < 1e-6
    g1 = v * g;
elseif lam < 0
    % P1 > P2: mu = -lam > 0, density proportional to exp(+mu * g1)
    mu = -lam;
    g1 = g + log(v + (1 - v) * exp(-mu * g)) / mu;
else
    % P1 < P2: lam > 0, density proportional to exp(-lam * g1)
    g1 = -log(1 - v * (1 - exp(-lam * g))) / lam;
end
g1 = max(0, min(g, g1));
g2 = max(0, g - g1);
end
