function generate_searcher_vectors(widthTable, outDir, suite)
% Replay shaped pilot signals at mf.out and use the production Searcher as oracle.
switch suite
    case 'wide'
        cases = {'awgn', 'qs', 'directed'};
        nCoherent = 1024; nSegments = 24; frameChips = 24576;
        nFrames = [6 6 10];
    case 'narrow'
        cases = {'awgn', 'qs'};
        nCoherent = 1024; nSegments = 24; frameChips = 24576;
        nFrames = [2 2];
    case 'short'
        cases = {'directed'};
        nCoherent = 64; nSegments = 3; frameChips = 256;
        nFrames = 10;
    otherwise
        error('Unknown suite %s', suite);
end
for k = 1:numel(cases)
    make_case(widthTable, outDir, cases{k}, nFrames(k), nCoherent, nSegments, frameChips);
end
end

function make_case(widthTable, outDir, name, nFrames, nCoherent, nSegments, frameChips)
seed = 4205;
override = struct('widthTable', widthTable, 'fixed', struct('Searcher', true), ...
    'searcherNc', nCoherent, 'searcherM', nSegments, 'seed', seed);
switch name
    case 'awgn'
        override.channelMode = 'awgn';
    case 'qs'
        override.channelMode = 'quasi_static';
        override.pathDelays = [2 7.5];
        override.searchWindowStart = 2;
        override.searchWindowLength = 10;
end
cfg = link_fx_config(override);
mf = fixed_fmt(cfg, 'mf.out', cfg.fx.signal);
avg = fixed_fmt(cfg, 'search.avgEnergy', cfg.fx.energy);
inst = fixed_fmt(cfg, 'search.instEnergy', cfg.fx.energy);
floorFmt = fixed_fmt(cfg, 'search.floorSum', cfg.fx.energy);

% Base pointer tracks 63 samples of look-ahead even for a smaller search window.
maxDelay = 63;
frameSamples = 4 * frameChips;
sampleCount = nFrames * frameSamples + maxDelay;
phase = 31543;
pnIdx = mod(phase + (0:nFrames * frameChips - 1).', numel(cfg.shortPn)) + 1;
pn = complex(cfg.shortPnI(pnIdx), cfg.shortPnQ(pnIdx));
start = repmat(cfg.searchWindowStartSamples, nFrames, 1);
len = repmat(cfg.searchWindowLengthSamples, nFrames, 1);
enable = true(nFrames, 1);
rng(seed, 'twister');

if strcmp(name, 'directed')
    rx = complex(zeros(sampleCount, 1));
    start(:) = 0;
    len(:) = 64;
    start(7:end) = 5;
    len(7:end) = 49;
    enable(4) = false;
    delays = [8 26 45; 9 26 45; 9 26 45; 9 26 45; 10 26 45; ...
        10 26 45; 10 26 45; 11 26 45; 11 26 45; 11 26 45];
    gains = [1 .8 .55; 1.55 .8 .55; 1.1 .85 1.35; 1.1 .85 1.35; ...
        1.35 .05 1.7; 1.35 .05 1.7; 0 0 0; .9 .85 .6; .9 .85 .9; .9 .85 .95];
    % Give every hypothesis a controlled pedestal and preserve an all-zero sweep.
    for f = 1:nFrames
        chips = (f - 1) * frameChips + (1:frameChips).';
        if f ~= 7
            for tau = 0:63
                idx = 4*(chips-1) + tau + 1;
                rx(idx) = rx(idx) + 0.35 * pn(chips);
            end
        end
        for p = 1:size(delays, 2)
            idx = 4*(chips-1) + delays(f,p) + 1;
            rx(idx) = rx(idx) + gains(f,p) * pn(chips) * exp(1j*(p-1)/3);
        end
    end
    % The zero frame follows a quiet guard of 63 samples from the prior frame.
    rx(6*frameSamples+1:7*frameSamples+63) = 0;
else
    pilot = complex(zeros(sampleCount, 1));
    pilot(1:4:nFrames*frameSamples) = pn / sqrt(2);
    taps = cfg.matchFilterTaps(:);
    shaped = conv(pilot, conv(taps, flip(taps)), 'same');
    fading = link_fading_init(cfg);
    rx = complex(zeros(sampleCount, 1));
    for p = 1:numel(cfg.pathDelaySamples)
        tau = cfg.pathDelaySamples(p);
        rx(tau+1:end) = rx(tau+1:end) + fading.lastGridH(p) * shaped(1:end-tau);
    end
    noiseSigma = 0.85;
    noise = noiseSigma * complex(randn(sampleCount,1), randn(sampleCount,1));
    rx = rx + conv(noise, taps, 'same');
end

fx_log_reset();
rxQ = fx_node(rx, mf, 'mf.out');
rx = double(rxQ);
path = fullfile(outDir, name);
write_rows([path '.samples'], '%d %d\n', [real(rxQ.q), imag(rxQ.q)]);
write_rows([path '.pn'], '%d %d\n', [real(pn)<0, imag(pn)<0]);
write_rows([path '.frames'], '%d %d %d\n', [start len enable]);
meta = fopen([path '.meta'], 'w');
assert(meta ~= -1);
fprintf(meta, '%d %d %d %d\n', nFrames, frameChips, sampleCount, maxDelay);
fclose(meta);

energyFile = fopen([path '.energy'], 'w');
decisionFile = fopen([path '.decision'], 'w');
assert(energyFile ~= -1 && decisionFile ~= -1);
closeExpected = onCleanup(@() close_expected(energyFile, decisionFile)); %#ok<NASGU>
win = []; state = struct(); prevActive = false(2,1); prevDelay = zeros(2,1);
hypotheses = 0; decisions = 0;
for f = 1:nFrames
    if ~enable(f), continue; end
    thisWin = [start(f) len(f)];
    if ~isequal(win, thisWin)
        state = struct('sweepCount', 0, 'avgEnergy', [], 'avgEnergyFx', [], ...
            'fingerDelays', zeros(2,1), 'fingerActive', false(2,1), ...
            'fingerChanged', false(2,1));
        win = thisWin;
    end
    cfg.searchWindowStartSamples = start(f);
    cfg.searchWindowLengthSamples = len(f);
    d = (start(f):start(f)+len(f)-1).';
    frameStart = (f-1) * frameSamples;
    phaseAtFrame = pnIdx((f-1)*frameChips+1) - 1;
    [state, info] = link_fx_searcher_step(rx(frameStart + (1:frameSamples+maxDelay)), ...
        phaseAtFrame, state, cfg);
    instQ = pow2(info.instEnergy, inst.F);
    fprintf(energyFile, '%d %d %d %d\n', [repmat(f,len(f),1) d instQ pow2(info.avgEnergy, avg.F)].');
    sel = all(abs(d - info.peaks.') >= cfg.minPathSeparationSamples, 2);
    floorQ = round(pow2(info.floorSum, floorFmt.F));
    % Reconfiguration starts a fresh MATLAB state but changes are relative to
    % the previous assignment visible to the streaming Finger block.
    changed = info.fingerActive ~= prevActive | ...
        (info.fingerActive & info.fingerDelays ~= prevDelay);
    fprintf(decisionFile, '%d %d %d %d %d %d %d %d %d\n', f, ...
        info.fingerDelays, bitmask(info.fingerActive), bitmask(changed), ...
        info.peaks, floorQ, nnz(sel));
    prevActive = info.fingerActive; prevDelay = info.fingerDelays;
    hypotheses = hypotheses + len(f);
    decisions = decisions + 1;
end
rep = fx_report();
overflows = sum(rep.Count(startsWith(rep.Node, 'search.')));
fprintf('%s: %d decisions, %d hypotheses, %d Searcher overflows\n', name, decisions, hypotheses, overflows);
end

function mask = bitmask(x)
mask = [1 2] * double(x);
end

function write_rows(path, format, values)
fid = fopen(path, 'w');
assert(fid ~= -1);
fprintf(fid, format, values.');
fclose(fid);
end

function close_expected(energyFile, decisionFile)
fclose(energyFile);
fclose(decisionFile);
end
