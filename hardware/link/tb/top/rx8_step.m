function rx8_step(name, rate)
% Check tracking and AGC recovery after each direction of a 10 dB step.
here = fileparts(mfilename('fullpath'));
root = fileparts(fileparts(fileparts(fileparts(here))));
addpath(fullfile(root, 'matlab', 'link_fx'), fullfile(root, 'matlab', 'link'), ...
    fullfile(root, 'matlab', 'link_noise'));
table = fullfile(root, 'hardware', 'link', 'widths', [name '.json']);
output = fullfile(root, 'results', 'link-rx8', sprintf('step_%s_%d.json', name, rate));
data = struct();
for delay = [0, 7]
    label = 'awgn';
    opts = struct('trafficRate', rate, 'startupFrames', 5, 'measureFrames', 53, ...
        'allFixed', true, 'hwFriendly', true, 'runGenie', false, ...
        'channelMode', 'awgn', 'EbNoDb', 2.0, 'seed', 20278100, ...
        'powerProfileFn', @(t) 10 * (t >= .22 & t < .42) - 10 * (t >= .62 & t < .82));
    if delay == 7
        label = 'static27';
        opts.channelMode = 'quasi_static';
        opts.pathDelays = [2; 7];
        opts.pathPowers = [1; .36];
        opts.staticH = [1; .6 * exp(.7i)] / sqrt(1.36);
        opts.seed = 20278200;
    end
    opts.widthTable = table;
    data.(label) = probe(opts);
end
fid = fopen(output, 'w');
assert(fid >= 0, 'Cannot write %s', output);
fprintf(fid, '%s\n', jsonencode(data, 'PrettyPrint', true));
fclose(fid);
end

function data = probe(opts)
cfg = link_fx_config(opts);
fx_log_reset();
sim = link_fx_run(cfg);
gain = sim.agcGainBlocksDb;
power = sim.powerProfileBlocksDb;
measured = cfg.startupFrames + (1:cfg.measureFrames);
locked = any(sim.fingerActiveTrace(measured, :), 2);
blockMs = 1000 * cfg.agcBlockSamples / (cfg.chipRate * cfg.samplesPerChip);
transitions = find(diff(power) ~= 0) + 1;
endBlocks = [transitions(2:end) - 1; numel(gain)];
recovery = zeros(size(transitions));
settled = zeros(size(transitions));
baseline = median(gain(transitions(1)-32:transitions(1)-1));
for k = 1:numel(transitions)
    before = transitions(k);
    last = endBlocks(k);
    steady = median(gain(last-31:last));
    settled(k) = steady;
    outside = find(abs(gain(before:last) - steady) > 1, 1, 'last');
    if ~isempty(outside), recovery(k) = outside * blockMs; end
end
data = struct('errors', sim.trackErrors, 'bits', sim.measuredBits, 'ber', sim.trackBer, ...
    'locked_frames', nnz(locked), 'frames', cfg.measureFrames, ...
    'exact_path_fraction', sim.fingerExactFrac, 'transitions_db', power(transitions) - power(transitions-1), ...
    'step_block', transitions, 'settling_ms', recovery, 'baseline_gain_db', baseline, ...
    'settled_gain_db', settled, 'transition_power_db', power(transitions), ...
    'stepping_gain_db', gain(transitions), 'true_delays', cfg.pathDelaySamples, ...
    'active', sim.fingerActiveTrace(measured,:), 'delays', sim.fingerDelaysTrace(measured,:), ...
    'block_gain_db', gain, 'block_power_db', power);
end
