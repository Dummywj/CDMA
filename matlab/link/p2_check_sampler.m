function p2_check_sampler(outDir)
% Validate qs_strat_sample weights and conditional g1|G distribution against
% plain CN(0, P_k) Monte Carlo (N = 2e6) and rejection sampling (KS test).
if nargin < 1 || isempty(outDir)
    outDir = fullfile(pwd, 'results', 'link-power', 'P2');
end
if ~exist(outDir, 'dir'), mkdir(outDir); end

N = 2000000;
stream = RandStream('mt19937ar', 'Seed', 20267701);
powerCases = {[1, 0.36], [0.5, 0.5]};
powerLabels = {'1:0.36', '0.5:0.5'};
snrs = [12, 18];
gammaEdges = [-6, -2, 0, 1.5, 3, 5, 8];

csvFile = fullfile(outDir, 'p2_sampler_weights_check.csv');
fid = fopen(csvFile, 'w');
fprintf(fid, 'power_ratio,ebno_db,stratum,w_exact,w_emp,abs_err,rel_err,z_score\n');

fprintf('=== Sampler Weight Check (N = %d plain CN(0,P_k) draws) ===\n', N);
fprintf('| Power | Eb/N0 | Max |w_emp - w_exact| | Max |z-score| | Status |\n');
fprintf('| --- | ---: | ---: | ---: | --- |\n');

for pi = 1:numel(powerCases)
    P = powerCases{pi} / sum(powerCases{pi});
    % Draw N independent (g1, g2) where gk = |hk|^2 ~ Exp(Pk)
    z1 = complex(randn(stream, N, 1), randn(stream, N, 1)) * sqrt(P(1)/2);
    z2 = complex(randn(stream, N, 1), randn(stream, N, 1)) * sqrt(P(2)/2);
    g1 = abs(z1).^2;
    g2 = abs(z2).^2;
    G = g1 + g2;

    for si = 1:numel(snrs)
        snr = snrs(si);
        plan = qs_strat_sample(P, snr, gammaEdges, ones(1, numel(gammaEdges)+1), 12345);
        wEx = plan.weights;
        gEdges = plan.gEdges;
        nS = numel(wEx);
        maxAbs = 0; maxZ = 0;
        for s = 1:nS
            cnt = sum(G >= gEdges(s) & G < gEdges(s+1));
            wEmp = cnt / N;
            se = sqrt(max(wEx(s) * (1 - wEx(s)) / N, eps));
            z = (wEmp - wEx(s)) / se;
            rel = (wEmp - wEx(s)) / max(wEx(s), eps);
            maxAbs = max(maxAbs, abs(wEmp - wEx(s)));
            maxZ = max(maxZ, abs(z));
            fprintf(fid, '%s,%d,%d,%.8e,%.8e,%.4e,%.4e,%.3f\n', ...
                powerLabels{pi}, snr, s, wEx(s), wEmp, wEmp - wEx(s), rel, z);
        end
        status = 'PASS';
        if maxZ > 4.0, status = 'CHECK'; end
        fprintf('| %s | %d | %.3e | %.2f | %s |\n', powerLabels{pi}, snr, maxAbs, maxZ, status);
    end

    % Conditional g1 | G KS test in 2 strata at 12 dB (strata 4: [0,1.5) dB and 6: [3,5) dB)
    plan12 = qs_strat_sample(P, 12, gammaEdges, [1, 1, 1, 5000, 1, 5000, 1, 1], 20267750 + pi);
    fprintf('\nConditional g1 | G KS test (%s at 12 dB, 5000 strat vs rejection):\n', powerLabels{pi});
    for s = [4, 6]
        inS = (G >= plan12.gEdges(s) & G < plan12.gEdges(s+1));
        g1Rej = g1(inS);
        g1Strat = abs(plan12.hCalls(plan12.stratumIdx == s, 1)).^2;
        [ksD, ksP] = ks_two_sample(g1Strat, g1Rej);
        fprintf('  Stratum %d (nRej=%d, nStrat=%d): KS D = %.4f, approx p = %.4f\n', ...
            s, numel(g1Rej), numel(g1Strat), ksD, ksP);
    end
end
fclose(fid);
fprintf('\nSaved %s\n', csvFile);
end

function [D, pVal] = ks_two_sample(x, y)
% Two-sample Kolmogorov-Smirnov statistic and asymptotic p-value (no toolbox needed).
x = sort(x(:)); y = sort(y(:));
nx = numel(x); ny = numel(y);
% Exact empirical CDF via upper-bound counts
allV = unique([x; y]);
[~, ix] = histc(x, [-inf; allV]); %#ok<HISTC>
[~, iy] = histc(y, [-inf; allV]); %#ok<HISTC>
cx = cumsum(accumarray(ix, 1, [numel(allV)+1, 1])) / nx;
cy = cumsum(accumarray(iy, 1, [numel(allV)+1, 1])) / ny;
D = max(abs(cx - cy));
en = sqrt((nx * ny) / (nx + ny));
lam = (en + 0.12 + 0.11 / en) * D;
k = (1:100).';
pVal = min(1, max(0, 2 * sum(((-1).^(k-1)) .* exp(-2 * (k.^2) * (lam^2)))));
end
