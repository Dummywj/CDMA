function verify_extra(mode, tableName)
% Compare the N3 simulator to the canonical fixed model or run the N5 step.
root = fileparts(fileparts(fileparts(mfilename('fullpath'))));
out = fullfile(root, 'results', 'link-verify');
addpath(fullfile(root, 'matlab', 'link_fx'), fullfile(root, 'matlab', 'link_noise'), fullfile(out, 'fast'));
path = fullfile(root, 'hardware', 'link', 'widths', 'search', [tableName '.json']);
ov = struct('trafficRate', 9600, 'startupFrames', 5, 'measureFrames', 3, ...
    'allFixed', true, 'hwFriendly', true, 'runGenie', false, ...
    'channelMode', 'awgn', 'EbNoDb', 2.512, 'widthTable', path);
switch mode
    case {'parity', 'parity-low'}
        rates = 9600;
        if strcmp(mode, 'parity-low'), rates = [4800, 2400]; end
        fields = {'softAllStore', 'txBitsMeasStore', 'trackFrameErrors', ...
            'agcGainBlocksDb', 'fingerDelaysTrace', 'fingerActiveTrace'};
        for rate = rates
            for delay = [0, 7, 7.5]
                call = ov;
                call.trafficRate = rate;
                call.seed = 70301000;
                call.recordSoftAll = true;
                if delay
                    call.channelMode = 'quasi_static';
                    call.pathPowers = [1; 0.36];
                    call.pathDelays = [2; delay];
                    call.staticH = [0.22 + 0.07i; -0.13 + 0.17i];
                    call.EbNoDb = 15.167 + 0.017 * (delay == 7.5);
                end
                ref = simulate(call, @link_fx_run);
                fast = simulate(call, @n3_fast_run);
                for field = fields
                    assert(isequaln(ref.(field{1}), fast.(field{1})), ...
                        '%s at %d bps delay %g differs at %s', tableName, rate, delay, field{1});
                end
                fprintf('PASS %s %d delay=%g fields=%d\n', tableName, rate, delay, numel(fields));
            end
        end
    case 'step'
        ov.EbNoDb = 2.0;
        ov.seed = 20269120;
        ov.measureFrames = 40;
        ov.powerProfileFn = @(t) 10 * (t >= 0.25 & t < 0.55);
        candidate = simulate(ov, @link_fx_run);
        saturation = fx_report();
        ov.widthTable = fullfile(root, 'hardware', 'link', 'widths', 'wide_f1.json');
        wide = simulate(ov, @link_fx_run);
        profile = candidate.powerProfileBlocksDb;
        candidateGain = candidate.agcGainBlocksDb;
        wideGain = wide.agcGainBlocksDb;
        assert(isequal(profile, wide.powerProfileBlocksDb));
        blockSeconds = 0.02 * 1024 / 98304;
        time = (0:numel(profile)-1).' * blockSeconds;
        [transitions, settlingBlocks, settledGainDb] = settling(profile, candidateGain);
        [~, wideBlocks, wideSettledGainDb] = settling(profile, wideGain);
        result = struct('table', tableName, 'blocks', numel(profile), 'block_seconds', blockSeconds, ...
            'transition_block', transitions, 'settling_blocks', settlingBlocks, ...
            'settling_ms', 1000 * blockSeconds * settlingBlocks, 'settled_gain_db', settledGainDb, ...
            'wide_settling_blocks', wideBlocks, 'wide_settled_gain_db', wideSettledGainDb, ...
            'gain_differing_blocks', nnz(candidateGain ~= wideGain), ...
            'candidate_errors', candidate.trackErrors, 'wide_errors', wide.trackErrors, ...
            'measured_bits', candidate.measuredBits, ...
            'saturation', table2struct(saturation(saturation.Count > 0, :)));
        trace = table(time, profile, candidateGain, wideGain);
        writetable(trace, fullfile(out, 'agc_step_trace.csv'));
        fid = fopen(fullfile(out, 'agc_step.json'), 'w');
        fprintf(fid, '%s\n', jsonencode(result, 'PrettyPrint', true));
        fclose(fid);
        fprintf('%s transition settling %s blocks\n', tableName, mat2str(settlingBlocks.'));
    otherwise
        error('Unknown verification operation %s', mode);
end
end

function sim = simulate(ov, runner)
cfg = link_fx_config(ov);
fx_log_reset();
sim = runner(cfg);
end

function [transitions, blocks, steady] = settling(profile, gains)
% Use the N5 steady-state median and the final excursion from its 1 dB band.
transitions = find(diff(profile) ~= 0) + 1;
ends = [transitions(2:end) - 1; numel(gains)];
blocks = zeros(size(transitions));
steady = zeros(size(transitions));
for k = 1:numel(transitions)
    steady(k) = median(gains(ends(k)-31:ends(k)));
    outside = find(abs(gains(transitions(k):ends(k)) - steady(k)) > 1, 1, 'last');
    if ~isempty(outside), blocks(k) = outside; end
end
end
