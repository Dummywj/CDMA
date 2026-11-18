function generate_viterbi_golden()
%GENERATE_VITERBI_GOLDEN Replay fixtures from the Phase 6 MATLAB decoder.
% From the project root: matlab -batch "addpath('hardware/tb'); generate_viterbi_golden"
tbDir = fileparts(mfilename('fullpath'));
outDir = fullfile(tbDir, 'viterbi');
addpath(fullfile(tbDir, '..', '..', 'matlab', 'syncrake'));
addpath(fullfile(tbDir, '..', '..', 'matlab', 'fixed'));

selected = fixed_quant_config('selected');
softFmt = selected.fx.nodes.soft_out;
config = selected.viterbi;
assert(softFmt.W == 14 && softFmt.F == 8);
assert(config.q == 8 && config.scale == 32 && config.metricWidth == 13);
assert(config.branchWidth == 9 && config.depth == 40);
assert(strcmp(config.normalization, 'minimum'));

stream = RandStream('mt19937ar', 'Seed', 753561);
frameBits = 192;
frameCount = 24;
trellis = poly2trellis(9, [753 561]);
payload = randi(stream, [0 1], frameBits, frameCount);
payload(:,1) = 0;
payload(:,2) = 1;
payload(:,3) = mod((0:frameBits-1)', 2);
assert(any(payload((end-7):end,2)));
encoded = zeros(2*frameBits, frameCount);
for frame = 1:frameCount
    encoded(:,frame) = convenc(payload(:,frame), trellis);
end
soft = 1 - 2*encoded;
soft(:,5) = 0;
soft(:,6) = repmat([1; 0] / 2^softFmt.F, frameBits, 1);
soft(:,7) = repmat([-8192; 8191] / 2^softFmt.F, frameBits, 1);
edgeCodes = [-1025 -1024 -1023 -1017 -1016 -9 -8 -7 -1 0 1 7 8 9 1016 1017 1023 1024 1025];
soft(:,8) = edgeCodes(1+mod(0:2*frameBits-1, numel(edgeCodes)))' / 2^softFmt.F;
snr = linspace(-2, 6, frameCount-8);
soft(:,9:end) = soft(:,9:end) + randn(stream, 2*frameBits, frameCount-8) .* 10.^(-snr/20);
soft = fx_quant(soft, softFmt, 'soft.out');
[codes, confidence, clipped] = quantized_inputs(soft, softFmt.F, config);

if evalin('base', 'exist(''cfg'', ''var'')')
    oldCfg = evalin('base', 'cfg');
    restore = onCleanup(@() assignin('base', 'cfg', oldCfg));
else
    restore = onCleanup(@() evalin('base', 'clear cfg'));
end
assignin('base', 'cfg', selected);
decoded = zeros(frameBits, frameCount);
for left = 1:4:frameCount
    frames = left:left+3;
    decoded(:,frames) = reshape(syncrake_step('Viterbi', soft(:,frames)), frameBits, 4);
end
assert(isequal(decoded(:,1:4), payload(:,1:4)), 'Noiseless MATLAB mismatch');
[expected, info] = vit_decode(soft, config);
assert(isequal(decoded, expected));
assert(sum(info.acsTies) > 0);
fprintf('Selected: %d frames, %d decoded bits, %d ACS ties, %d clipped reliabilities\n', ...
    frameCount, numel(decoded), sum(info.acsTies), nnz(clipped));
write_frames(fullfile(outDir, 'selected.mem'), codes, confidence, clipped, decoded);

% Store the quantizer transitions and check every signed code in simulation.
allCodes = (-2^(softFmt.W-1):2^(softFmt.W-1)-1)';
[~, allConfidence, allClipped] = quantized_inputs(allCodes / 2^softFmt.F, softFmt.F, config);
runs = [true; diff(allConfidence) ~= 0 | diff(allClipped) ~= 0];
fid = fopen(fullfile(outDir, 'reliability_runs.mem'), 'w');
assert(fid >= 0);
closeRuns = onCleanup(@() fclose(fid));
fprintf(fid, '%04x%03x\n', [allCodes(runs) + 2^(softFmt.W-1) ...
    allConfidence(runs) + 2^config.q*allClipped(runs)]');

config.q = 4;
config.scale = 2;
config.metricWidth = 4;
config.branchWidth = 5;
config.depth = 12;
softF = 6;
codes = randi(stream, [-512 511], 106, 6);
generate_case(outDir, 'narrow_metric', codes, softF, config, true);

config.metricWidth = 9;
config.depth = 8;
% Exercise the quantizer's left-shift path in addition to full traceback.
config.scale = 2^(softF+1);
codes = randi(stream, [-6 6], 16, 6);
generate_case(outDir, 'full_trace', codes, softF, config, false);

config.scale = 2;
config.depth = 1;
codes = randi(stream, [-384 383], 24, 6);
generate_case(outDir, 'depth_one', codes, softF, config, false);
end

function generate_case(outDir, name, codes, softF, config, expectPathClip)
soft = codes / 2^softF;
[~, confidence, clipped] = quantized_inputs(soft, softF, config);
fx_log_reset();
decoded = vit_decode(soft, config);
logged = fx_report();
count = logged.Count(strcmp(logged.Node, 'vit.path'));
assert(isscalar(count) && (count > 0) == expectPathClip);
fprintf('%s: %d frames, %d decoded bits, %d clipped path candidates\n', ...
    name, size(decoded,2), numel(decoded), count);
write_frames(fullfile(outDir, [name '.mem']), codes, confidence, clipped, decoded);
end

function [codes, confidence, clipped] = quantized_inputs(soft, softF, config)
codes = pow2(soft, softF);
input = (2^config.q-1)/2 - config.scale*soft;
confidence = fx_quant(input, fx_fmt(config.q, 0, 'signed', false), 'vit.soft');
unclipped = fx_quant(input, fx_fmt(24, 0), 'fixture.wide');
clipped = confidence ~= unclipped;
end

function write_frames(filename, codes, confidence, clipped, decoded)
fid = fopen(filename, 'w');
assert(fid >= 0);
closeFrames = onCleanup(@() fclose(fid));
codes = mod(codes(:), 2^14);
confidence = confidence(:);
clipped = clipped(:);
flags = 4*clipped(1:2:end) + 2*clipped(2:2:end) + decoded(:);
records = [codes(1:2:end)' ; codes(2:2:end)' ; confidence(1:2:end)' ; confidence(2:2:end)' ; flags'];
fprintf(fid, '%04x%04x%02x%02x%01x\n', records);
end
