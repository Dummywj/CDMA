function export_top()
% Capture every receiver boundary from a probe-only copy of link_fx_run.
tbDir = fileparts(mfilename('fullpath'));
root = fullfile(tbDir, '..', '..', '..', '..');
outDir = getenv('TOP_CASE_DIR');
widthPath = getenv('TOP_WIDTH_TABLE');
label = getenv('TOP_CASE');
addpath(fullfile(root, 'matlab', 'link_fx'), fullfile(root, 'matlab', 'link'), outDir);

source = fileread(fullfile(root, 'matlab', 'link_fx', 'link_fx_run.m'));
source = capture(source, "function out = link_fx_run(cfg)", ...
    "function out = link_fx_top_capture(cfg)");
source = insert_after(source, "maxDelay = cfg.searchWindowStartSamples + cfg.searchWindowLengthSamples - 1;", [
    "if cfg.topNewWindowFrame > 0"
    "    maxDelay = 63;"
    "end"
]);
source = capture(source, "    pnIdx = mod(chipStartTx + (0:nChips-1).', pnLen) + 1;", [
    "    txPhase = double(cfg.timingInit.pnPhase + cfg.timingInit.frameOffsetChips);"
    "    pnIdx = mod(txPhase + chipStartTx + (0:nChips-1).', pnLen) + 1;"
]);
source = insert_after(source, "    agcTraceBlocks(:, txIdx) = blockGainsDb;", ...
    "    top.adc{txIdx} = adcWave;");
source = insert_after(source, "    mfQueue = [mfQueue; mfRaw]; %#ok<AGROW>", ...
    "    top.mf{txIdx} = mfRaw;");
source = insert_after(source, "        curActive = searchState.fingerActive;", [
    "        top.assignment(rxFrameIdx,:) = [curDelays.', curActive.' * [1; 2], fingerSegId];"
    "        if rxFrameIdx == cfg.topNewWindowFrame"
    "            cfg.searchWindowStartSamples = 0;"
    "            cfg.searchWindowLengthSamples = 64;"
    "        end"
]);
source = insert_after(source, "        w = walshCodes(:, ch);", [
    "        if f == 2 && ch == idxTrafficCh"
    "            w = cfg.topWalsh2;"
    "        end"
]);
source = insert_after(source, "            errTrack = (decBits ~= txBitsStore(:, decodedFrameIdx));", [
    "            top.hhat{decodedFrameIdx} = hHat;"
    "            top.soft{decodedFrameIdx} = soft;"
    "            top.vitInput{decodedFrameIdx} = softComb(:);"
    "            top.bits{decodedFrameIdx} = decBits;"
    "            top.frameActive(decodedFrameIdx) = any(actFrame(:));"
]);
source = capture(source, "            [searchState, sInfo] = link_fx_searcher_step(rxFrame, pnPhaseRx, searchState, cfg);", [
    "            prev = searchState;"
    "            if rxFrameIdx == cfg.topNewWindowFrame"
    "                searchState.sweepCount = 0;"
    "                searchState.avgEnergy = [];"
    "                searchState.avgEnergyFx = [];"
    "                searchState.fingerDelays(:) = 0;"
    "                searchState.fingerActive(:) = false;"
    "            end"
    "            [searchState, sInfo] = link_fx_searcher_step(rxFrame, pnPhaseRx, searchState, cfg);"
    "            searchState.fingerChanged = (prev.fingerActive ~= searchState.fingerActive) | ..."
    "                (searchState.fingerActive & prev.fingerDelays ~= searchState.fingerDelays);"
    "            top.search{rxFrameIdx} = sInfo;"
    "            top.search{rxFrameIdx}.fingerChanged = searchState.fingerChanged;"
]);
source = insert_after(source, "out.trackErrors = sum(trackFrameErr(measIdx));", [
    "out.top = top;"
    "out.top.gain = [agcTraceBlocks(:); agcState.gainDb] / cfg.agcStepDb;"
]);
file = fopen(fullfile(outDir, 'link_fx_top_capture.m'), 'w');
assert(file >= 0);
fprintf(file, '%s', source);
fclose(file);

opts = struct('allFixed', true, 'widthTable', widthPath, 'runGenie', false, ...
    'channelMode', 'awgn', 'seed', 27421, 'EbNoDb', 2, ...
    'trafficRate', 9600, 'startupFrames', 1, 'measureFrames', 2);
tokens = split(string(label), "_");
stratum = 0;
gammaDb = 0;
if tokens(1) == "low"
    opts.trafficRate = str2double(tokens(2));
    opts.measureFrames = 4;
    opts.EbNoDb = 2.512;
    if tokens(3) ~= "awgn"
        opts.channelMode = 'quasi_static';
        opts.pathDelays = [2; 7 + .5*(tokens(3) ~= "qs7")];
        opts.pathPowers = [1; .36];
        opts.staticH = [.21+.04i; -.11+.14i];
        opts.EbNoDb = 15.167 + .017*(tokens(3) ~= "qs7");
        if tokens(3) == "strong", opts.staticH = [2+.1i; 1-.4i]; end
        gammaDb = opts.EbNoDb + 10*log10(sum(abs(opts.staticH).^2));
    end
elseif tokens(1) == "qs"
    delay = str2double(tokens(2));
    stratum = str2double(tokens(3));
    opts.channelMode = 'quasi_static';
    opts.pathDelays = [2; delay];
    opts.EbNoDb = 15;
    perStratum = ones(1, 8);
    perStratum(8) = 128;
    plan = qs_strat_sample([1; 0.36], opts.EbNoDb, [], perStratum, 20266001);
    candidates = plan.hCalls(plan.stratumIdx == stratum, :);
    [~, strongest] = max(sum(abs(candidates).^2, 2));
    opts.staticH = candidates(strongest, :).';
    gammaDb = opts.EbNoDb + 10*log10(sum(abs(opts.staticH).^2));
    if stratum == 8
        opts.trafficRate = 2400;
    end
elseif tokens(1) == "awgn"
    opts.trafficRate = str2double(tokens(2));
    opts.EbNoDb = str2double(tokens(3));
    opts.measureFrames = str2double(tokens(4));
elseif strcmp(label, 'step')
    opts.measureFrames = 21;
    opts.powerProfileFn = @(t) 10*(t >= 0.10 & t < 0.20) - 10*(t >= 0.28 & t < 0.38);
elseif strcmp(label, 'hooks')
    opts.channelMode = 'quasi_static';
    opts.pathDelays = [2; 7.5];
    opts.staticH = [0.84 + 0.23i; -0.79 + 0.34i];
    opts.EbNoDb = 15;
    opts.measureFrames = 4;
    opts.searchWindowStart = 0.5;
    opts.searchWindowLength = 12;
    opts.timingInit = struct('sysChipCount', int64(2^48-77), ...
        'pnPhase', int64(30789), 'frameOffsetChips', int64(1234));
else
    error('Unknown receiver case %s', label);
end

cfg = link_fx_config(opts);
cfg.topWalsh2 = cfg.trafficWalsh;
cfg.topNewWindowFrame = 0;
if strcmp(label, 'hooks')
    walsh = hadamard(64);
    cfg.topWalsh2 = walsh(:, 6);
    cfg.topNewWindowFrame = 3;
end
fx_log_reset();
out = link_fx_top_capture(cfg);
writetable(fx_report(), fullfile(outDir, 'overflow.csv'));
top = out.top;
frames = numel(top.bits);
nTotal = cfg.payloadPerFrame + cfg.tailBitCount;
nSymbols = frames * cfg.symbolsPerFrame;
tailSymbols = (cfg.pilotFilterLen - 1)/2;
nChips = 64 * (nSymbols + tailSymbols);
nSamples = cfg.matchFilterGroupDelay + (nChips-1)*cfg.samplesPerChip + 79 + 1;
nGain = floor(nSamples / cfg.agcBlockSamples);
% The pilot filter tail may include another complete short sweep, but no publication.
nSweeps = frames + (cfg.searcherNc * cfg.searcherM <= 64 * tailSymbols);
assert(nSweeps == nnz(~cellfun(@isempty, top.search(1:nSweeps))));
assert(numel(top.adc) * cfg.samplesPerFrame >= nSamples);
assert(all(isfinite(top.gain)));
if strcmp(label, 'hooks')
    assert(any(bitand(uint8(top.assignment(1:frames,3)), 2)), 'Alternate Walsh finger was never active');
end
if strcmp(label, 'awgn_9600_0.5_20')
    assert(out.trackErrors > 0 && all(top.frameActive(2:end)), 'Low SNR must exercise active decoding with bit errors');
end

file = fopen(fullfile(outDir, 'config.txt'), 'w');
assert(file >= 0);
fprintf(file, '%d %d %d %d %d %d %d %d %d %d %d %d\n', ...
    nSamples, nGain, frames, nTotal, cfg.payloadPerFrame, cfg.tailBits, cfg.rateRepetition, ...
    cfg.searchWindowStartSamples, cfg.searchWindowLengthSamples, cfg.topNewWindowFrame, nSymbols, nChips);
fprintf(file, '%d %d %d\n', cfg.timingInit.sysChipCount, cfg.timingInit.pnPhase, cfg.timingInit.frameOffsetChips);
for w = [cfg.trafficWalsh, cfg.topWalsh2]
    bits = sum(bitshift(uint64(w < 0), (0:63).'), 'native');
    fprintf(file, '%s\n', dec2hex(bits, 16));
end
fclose(file);

adc = vertcat(top.adc{:});
mf = vertcat(top.mf{:});
write_matrix('samples', [iq_codes(adc(1:nSamples), cfg.fx.nodes.adc_out), ...
    iq_codes(mf(1:nSamples), cfg.fx.nodes.mf_out)]);
write_matrix('gain', [top.gain(1:nGain), top.gain(2:nGain+1)]);
write_matrix('assignments', top.assignment(1:frames+1, :));

energy = cell(nSweeps, 1);
decisions = zeros(nSweeps, 8);
for frame = 1:nSweeps
    s = top.search{frame};
    start = cfg.searchWindowStartSamples;
    if cfg.topNewWindowFrame > 0 && frame >= cfg.topNewWindowFrame
        start = 0;
    end
    d = (start:start+numel(s.instEnergy)-1).';
    floorCount = nnz(abs(d-s.peaks(1)) >= cfg.minPathSeparationSamples & ...
        abs(d-s.peaks(2)) >= cfg.minPathSeparationSamples);
    energy{frame} = [d, codes(s.instEnergy, cfg.fx.nodes.search_instEnergy), ...
        codes(s.avgEnergy, cfg.fx.nodes.search_avgEnergy)];
    decisions(frame,:) = [s.fingerDelays.', s.fingerActive.' * [1; 2], ...
        s.fingerChanged.' * [1; 2], s.peaks.', codes(s.floorSum, cfg.fx.nodes.search_floorSum), floorCount];
end
write_matrix('energy', vertcat(energy{:}));
write_matrix('decisions', decisions(1:frames,:));
write_matrix('frame_active', top.frameActive(:));
write_matrix('hhat', iq_codes(vertcat(top.hhat{:}), cfg.fx.nodes.pilot_hHat));
write_matrix('mrc', codes(vertcat(top.soft{:}), cfg.fx.nodes.rake_soft));
vitInput = vertcat(top.vitInput{:});
vitCode = fx_quant((2^cfg.vit.q - 1)/2 - pow2(vitInput, cfg.vit.shift), ...
    fx_fmt(cfg.vit.q, 0, 'signed', false), 'vit.soft');
write_matrix('vit', [codes(vitInput, cfg.fx.nodes.rake_soft), vitCode]);
write_matrix('bits', vertcat(top.bits{:}));
railHits = nnz(vitCode == 0 | vitCode == 2^cfg.vit.q-1);
if stratum == 8 && contains(widthPath, 'wide_f1.json')
    assert(railHits > 0, 'Strong QS call needs Viterbi soft clipping');
end
fprintf('VECTOR,%d,%d,%d,%d,%d,%.6f,%d\n', frames, out.trackErrors, ...
    nnz(top.frameActive), railHits, stratum, gammaDb, nnz(diff(top.gain(1:nGain+1))));
fprintf('Generated %s on %s\n', label, getenv('TOP_HOST'));

    function write_matrix(name, data)
        fid = fopen(fullfile(outDir, [name '.txt']), 'w');
        assert(fid >= 0);
        cleanup = onCleanup(@() fclose(fid)); %#ok<NASGU>
        fprintf(fid, [repmat('%.0f ', 1, size(data, 2)-1), '%.0f\n'], data.');
    end
end

function text = capture(text, anchor, replacement)
assert(count(text, anchor) == 1, 'Probe anchor changed: %s', anchor);
text = strrep(text, char(anchor), char(join(replacement, newline)));
end

function text = insert_after(text, anchor, additions)
text = capture(text, anchor, [anchor; additions]);
end

function q = codes(x, fmt)
q = round(pow2(x, fmt.F));
end

function q = iq_codes(x, fmt)
q = codes(reshape(permute(cat(3, real(x), imag(x)), [1 3 2]), size(x, 1), []), fmt);
end
