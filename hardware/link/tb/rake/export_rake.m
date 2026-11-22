function export_rake(outDir, widthTable, channel, rate)
% Replay the actual MF output and compare the exact fixed-point RAKE boundaries.
tbDir = fileparts(mfilename('fullpath'));
root = fullfile(tbDir, '..', '..', '..', '..');
addpath(fullfile(root, 'matlab', 'link_fx'));
addpath(outDir);
cleanupPath = onCleanup(@() rmpath(outDir)); %#ok<NASGU>

source = fileread(fullfile(root, 'matlab', 'link_fx', 'link_fx_run.m'));
source = inject(source, 'function out = link_fx_run(cfg)', ...
    'function out = link_fx_rake_capture(cfg)');
% Known assignments exercise consecutive active, inactive, and reassigned
% segments on QS even when an unusually narrow Searcher cannot acquire.
source = inject(source, '        % Configurable multi-Walsh finger despreading (Req 5c).', joinlines([
    "        rakeSeg = fingerSegId;"
    "        if cfg.rakeTbForceAssignments"
    "            curDelays = cfg.pathDelaySamples(:);"
    "            curActive = [true; rxFrameIdx ~= 2];"
    "            rakeSeg = [0, rxFrameIdx >= 3];"
    "            if rxFrameIdx >= 4"
    "                curDelays(2) = curDelays(2) - 1;"
    "                rakeSeg(2) = 2;"
    "            end"
    "        end"
]));
source = inject(source, '        zTraffic = walshOut(:, :, idxTrafficCh);', joinlines([
    "        zTraffic = walshOut(:, :, idxTrafficCh);"
    "        chipBase = 1:osr:nChips*osr;"
    "        rake.capture(rxFrameIdx) = struct( ..."
    "            'i', pnI, 'q', pnQ, 'samples', rxFrame(chipBase(:) + curDelays(:).'), ..."
    "            'active', curActive.', 'segment', rakeSeg, 'y', yPilot, 'z', zTraffic, 'h', []);"
]));
source = inject(source, 'segMat = repmat(fingerSegId, nSyms, 1);', ...
    'segMat = repmat(rakeSeg, nSyms, 1);');
source = inject(source, '            hHatQueue = [hHatQueue; hHatNew]; %#ok<AGROW>', joinlines([
    "            hHatQueue = [hHatQueue; hHatNew]; %#ok<AGROW>"
    "            rake.capture(rxFrameIdx).h = hHatNew;"
]));
source = inject(source, '            errTrack = (decBits ~= txBitsStore(:, decodedFrameIdx));', joinlines([
    "            rake.decoded(decodedFrameIdx) = struct('soft', soft, 'combined', softComb);"
    "            errTrack = (decBits ~= txBitsStore(:, decodedFrameIdx));"
]));
source = inject(source, 'if recProbes, out.probes = probes; end', ...
    'out = rake;');
source = inject(source, '        w = walshCodes(:, ch);', joinlines([
    "        w = walshCodes(:, ch);"
    "        if f == 2 && ch == idxTrafficCh && cfg.rakeTbForceAssignments"
    "            w = cfg.rakeTbSecondWalsh;"
    "        end"
]));
file = fopen(fullfile(outDir, 'link_fx_rake_capture.m'), 'w');
assert(file >= 0);
fprintf(file, '%s', source);
fclose(file);

opts = struct('allFixed', true, 'widthTable', widthTable, 'runGenie', false, ...
    'trafficRate', rate, 'startupFrames', 1, 'measureFrames', 3, ...
    'seed', 27421 + rate, 'EbNoDb', 2);
if strcmp(channel, 'qs')
    opts.channelMode = 'quasi_static';
    opts.pathDelays = [2; 7.5];
    opts.staticH = [0.84 + 0.23i; -0.49 + 0.34i];
    opts.EbNoDb = 12;
else
    opts.channelMode = 'awgn';
end
cfg = link_fx_config(opts);
cfg.rakeTbForceAssignments = strcmp(channel, 'qs');
cfg.rakeTbSecondWalsh = cfg.trafficWalsh;
if cfg.rakeTbForceAssignments
    walsh = hadamard(64);
    cfg.rakeTbSecondWalsh = walsh(:, 6);
end
rake = link_fx_rake_capture(cfg);

nAligned = numel(rake.decoded) * cfg.symbolsPerFrame;
nSymbols = nAligned + (cfg.pilotFilterLen - 1) / 2;
nChips = nSymbols * 64;
fMf = fixed_fmt(cfg, 'mf.out', cfg.fx.signal);
fPilot = fixed_fmt(cfg, 'pilot.sym', cfg.fx.signal);
fTraffic = fixed_fmt(cfg, 'rake.sym', cfg.fx.signal);
fHat = fixed_fmt(cfg, 'pilot.hHat', cfg.fx.signal);
fSoft = fixed_fmt(cfg, 'rake.soft', cfg.fx.soft);

file = fopen(fullfile(outDir, 'config.txt'), 'w');
assert(file >= 0);
fprintf(file, '%d %d %d %d\n', cfg.rateRepetition, nChips, nSymbols, nAligned);
for w = [cfg.trafficWalsh, cfg.rakeTbSecondWalsh]
    packed = sum(bitshift(uint64(w < 0), (0:63).'), 'native');
    fprintf(file, '%s\n', dec2hex(packed, 16));
end
fclose(file);

file = fopen(fullfile(outDir, 'chips.txt'), 'w');
assert(file >= 0);
for k = 1:numel(rake.capture)
    frame = rake.capture(k);
    count = min(cfg.chipsPerFrame, nChips - (k-1)*cfg.chipsPerFrame);
    mask = frame.active * [1; 2];
    data = [frame.i < 0, frame.q < 0, iq_codes(frame.samples, fMf), ...
        repmat([mask, frame.segment], cfg.chipsPerFrame, 1)];
    fprintf(file, '%d %d %d %d %d %d %d %d %d\n', data(1:count, :).');
end
fclose(file);

y = vertcat(rake.capture.y);
z = vertcat(rake.capture.z);
h = vertcat(rake.capture.h);
active = repelem(vertcat(rake.capture.active), cfg.symbolsPerFrame, 1);
write_matrix(outDir, 'symbols.txt', [iq_codes(y(1:nSymbols, :), fPilot), ...
    iq_codes(z(1:nSymbols, :), fTraffic)]);
write_matrix(outDir, 'aligned.txt', [iq_codes(h(1:nAligned, :), fHat), ...
    iq_codes(z(1:nAligned, :), fTraffic), active(1:nAligned, :) * [1; 2]]);
write_matrix(outDir, 'mrc.txt', round(pow2(vertcat(rake.decoded.soft), fSoft.F)));
write_matrix(outDir, 'combined.txt', round(pow2(vertcat(rake.decoded.combined), fSoft.F)));
assert(any(active(:)) && all(isfinite(y(:))) && any(y(:)), 'RAKE vector has no active pilot');
fprintf('Exported %d aligned symbols, %d active symbols, %d nonzero combined soft values (%s %d).\n', ...
    nAligned, nnz(any(active(1:nAligned, :), 2)), nnz(vertcat(rake.decoded.combined)), channel, rate);
end

function text = inject(text, before, after)
assert(count(text, before) == 1, 'Probe anchor changed: %s', before);
text = strrep(text, before, after);
end

function s = joinlines(lines)
s = char(join(lines, newline));
end

function codes = iq_codes(x, f)
codes = round(pow2([real(x(:, 1)), imag(x(:, 1)), real(x(:, 2)), imag(x(:, 2))], f.F));
end

function write_matrix(outDir, name, data)
file = fopen(fullfile(outDir, name), 'w');
assert(file >= 0);
fmt = [repmat('%d ', 1, size(data, 2)-1), '%d\n'];
fprintf(file, fmt, data.');
fclose(file);
end
