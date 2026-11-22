function export_frontend(widthPath, outDir, channelDir, fullLength)
% Export integer codes from the fixed MATLAB receiver front end.
cfg = link_fx_config(struct('widthTable', widthPath, ...
    'fixed', struct('ADC', true, 'AGC', true, 'MF', true)));
b = cfg.agcBlockSamples;
for scenario = ["awgn", "qs"]
    channel = load(fullfile(channelDir, scenario + ".mat"), 'wave');
    wave = channel.wave;
    if ~fullLength
        wave = wave(1:8*b);
    end
    export_case(cfg, wave, cfg.samplesPerFrame, [], fullfile(outDir, scenario));
end

% Silence, a low-power run to the upper VGA limit, a frozen block, and high power.
% Correct the analog amplitudes for the expected wide-table VGA gain so the
% directed low/high blocks keep driving the same threshold decisions.
if fullLength
    lowBlocks = 50;
    highBlocks = 100;
else
    lowBlocks = 3;
    highBlocks = 4;
end
lowIdx = min(0:lowBlocks-1, 48);
highIdx = max(min(lowBlocks, 48) - (0:highBlocks-1), -48);
levels = [0, (1/8) * 10.^(-lowIdx/40), 2, 2 * 10.^(-highIdx/40)];
wave = repelem(levels(:), b) * complex(3/5, 4/5);
export_case(cfg, wave, b, lowBlocks+2, fullfile(outDir, 'directed'));

[~, bitsI, bitsQ] = short_pn();
writematrix([bitsI, bitsQ], fullfile(outDir, 'pn.txt'), 'Delimiter', 'space');
end

function export_case(cfg, wave, chunkSize, frozenChunk, caseDir)
if ~exist(caseDir, 'dir'), mkdir(caseDir); end
fx_log_reset();
fAdc = fixed_fmt(cfg, 'adc.out', cfg.fx.signal);
fMf = fixed_fmt(cfg, 'mf.out', cfg.fx.signal);
state = struct('gainDb', 0, 'gainIdx', 0);
history = [];
adcFile = open_output(caseDir, 'adc.txt');
mfFile = open_output(caseDir, 'mf.txt');
gainFile = open_output(caseDir, 'gain.txt');
closers = onCleanup(@() cellfun(@fclose, {adcFile, mfFile, gainFile})); %#ok<NASGU>

for first = 1:chunkSize:numel(wave)
    last = min(first + chunkSize - 1, numel(wave));
    frozen = ismember((first-1)/chunkSize+1, frozenChunk);
    [adc, ~, gainDb, state] = link_fx_agc_step(wave(first:last), state, cfg, frozen);
    [mf, history] = link_fx_fir(adc, history, cfg.matchFilterTaps, cfg, 'mf');
    adc = adc * 2^fAdc.F;
    mf = mf * 2^fMf.F;
    fprintf(adcFile, '%.0f %.0f\n', [real(adc), imag(adc)].');
    fprintf(mfFile, '%.0f %.0f\n', [real(mf), imag(mf)].');
    inputIdx = round(gainDb / cfg.agcStepDb);
    outputIdx = [inputIdx(2:end); state.gainIdx];
    fprintf(gainFile, '%d %d %d\n', [repmat(frozen, size(inputIdx)), inputIdx, outputIdx].');
end
writetable(fx_report(), fullfile(caseDir, 'overflow.csv'));
end

function fid = open_output(folder, filename)
fid = fopen(fullfile(folder, filename), 'wt');
assert(fid >= 0, 'Could not create %s', filename);
end
