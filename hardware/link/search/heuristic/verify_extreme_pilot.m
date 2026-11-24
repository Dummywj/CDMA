function verify_extreme_pilot(wrapper)
% Check narrowed, saturating and misaligned pilot MA against the unmodified model.
addpath('matlab/link_fx', 'matlab/link', 'matlab/syncrake', 'matlab/fixed');
table = jsondecode(fileread('hardware/link/widths/heuristic/heuristic_aggressive.json'));
rng(239013, 'twister');
for caseNo = 1:12
    table.nodes.pilot_sym = [6 + mod(caseNo, 2), 5 + mod(caseNo, 3)];
    table.nodes.pilot_maAcc = [9 + mod(caseNo, 5), 4 + mod(caseNo, 4)];
    cfg = link_fx_config(struct('allFixed', true, 'widthTable', table));
    referenceState = [];
    fastState = [];
    for block = 1:3
        n = 128;
        signal = (randn(n, 2) + 1j * randn(n, 2)) ./ (2 + mod(caseNo, 4));
        segments = block + floor([(1:n).', (5:n+4).'] / 37);
        active = rand(n, 2) > 0.1;
        [reference, referenceState] = link_fx_pilot_ma(signal, segments, active, referenceState, cfg);
        addpath(wrapper, '-begin');
        assert(startsWith(which('link_fx_pilot_ma'), fullfile(pwd, wrapper)));
        [fast, fastState] = link_fx_pilot_ma(signal, segments, active, fastState, cfg);
        rmpath(wrapper);
        assert(isequal(reference, fast) && isequaln(referenceState, fastState));
    end
end
fprintf('PASS: 12 pilot format sets, three streaming blocks each.\n');
end
