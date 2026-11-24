function verify_extreme_fir(wrapper)
% Compare output and history across multiple streamed blocks and MF formats.
addpath('matlab/link_fx', 'matlab/link', 'matlab/syncrake', 'matlab/fixed');
table = jsondecode(fileread('hardware/link/widths/heuristic/heuristic_aggressive.json'));
rng(236131, 'twister');
for caseNo = 1:24
    % Cases include width cuts that clip products and sums, left and right
    % alignment around the product point, and inputs that hit each ADC rail.
    table.nodes.mf_input = [6 - mod(caseNo, 3), 4 - mod(caseNo, 2)];
    table.nodes.mf_coef = [8 + mod(caseNo, 2), 7 + mod(caseNo, 3)];
    table.nodes.mf_product = [4 + mod(caseNo, 9), 6 + mod(caseNo, 8)];
    table.nodes.mf_acc = [5 + mod(caseNo, 11), 7 + mod(caseNo, 7)];
    cfg = link_fx_config(struct('allFixed', true, 'widthTable', table));
    cfg.fx.exactFIR = false;
    taps = randn(48, 1) / 5;
    referenceState = [];
    fastState = [];
    for i = 1:3
        signal = (randn(281, 1) + 1j * randn(281, 1)) * mod(caseNo, 4);
        if mod(caseNo, 4) == 1, signal = real(signal); end
        [reference, referenceState] = link_fx_fir(signal, referenceState, taps, cfg, 'mf');
        addpath(wrapper, '-begin');
        assert(startsWith(which('link_fx_fir'), fullfile(pwd, wrapper)));
        [fast, fastState] = link_fx_fir(signal, fastState, taps, cfg, 'mf');
        rmpath(wrapper);
        assert(isequal(reference, fast) && isequal(referenceState.q, fastState.q));
    end
end
fprintf('PASS: 24 format sets, three streaming blocks each.\n');
end
