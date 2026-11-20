function st = qs_strat_stats(callBer, callFer, stratumIdx, weights, nBoot, seed)
% Compute stratified mean, analytic standard error, and stratified percentile
% 95% bootstrap CIs for quasi-static per-call BER and FER.
if nargin < 5 || isempty(nBoot), nBoot = 2000; end
if nargin < 6 || isempty(seed), seed = 20266999; end

callBer = callBer(:);
callFer = callFer(:);
stratumIdx = stratumIdx(:);
weights = weights(:);
nStrata = numel(weights);

berMean = 0; ferMean = 0;
berVar = 0; ferVar = 0;
stratumBer = zeros(nStrata, 1);
stratumFer = zeros(nStrata, 1);
stratumCounts = zeros(nStrata, 1);

idxByS = cell(nStrata, 1);
for s = 1:nStrata
    idx = find(stratumIdx == s);
    idxByS{s} = idx;
    ns = numel(idx);
    stratumCounts(s) = ns;
    if ns == 0, continue; end
    stratumBer(s) = mean(callBer(idx));
    stratumFer(s) = mean(callFer(idx));
    berMean = berMean + weights(s) * stratumBer(s);
    ferMean = ferMean + weights(s) * stratumFer(s);
    if ns > 1
        berVar = berVar + (weights(s)^2) * var(callBer(idx), 0) / ns;
        ferVar = ferVar + (weights(s)^2) * var(callFer(idx), 0) / ns;
    end
end

stream = RandStream('mt19937ar', 'Seed', seed);
bootBer = zeros(nBoot, 1);
bootFer = zeros(nBoot, 1);
for s = 1:nStrata
    idx = idxByS{s};
    ns = numel(idx);
    if ns == 0 || weights(s) == 0, continue; end
    bVals = callBer(idx);
    fVals = callFer(idx);
    draw = randi(stream, ns, ns, nBoot);
    bootBer = bootBer + weights(s) * mean(bVals(draw), 1).';
    bootFer = bootFer + weights(s) * mean(fVals(draw), 1).';
end

st = struct();
st.ber = berMean;
st.fer = ferMean;
st.berSe = sqrt(berVar);
st.ferSe = sqrt(ferVar);
st.berCi = prctile(bootBer, [2.5, 97.5]);
st.ferCi = prctile(bootFer, [2.5, 97.5]);
st.stratumBer = stratumBer;
st.stratumFer = stratumFer;
st.stratumCounts = stratumCounts;
st.bootBer = bootBer;
st.bootFer = bootFer;
end
