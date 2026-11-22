function make_frontend_channels(linkFxDir, outDir)
% Capture two uninterrupted channel frames before VGA/ADC from link_fx_run.
% The instrumented copy is generated in results so the model stays canonical.
source = fileread(fullfile(linkFxDir, 'link_fx_run.m'));
declaration = 'function out = link_fx_run(cfg)';
anchor = '    % --- 3. Analog VGA -> ADC -> Digital AGC -> Rx Matched Filter ---';
assert(numel(strfind(source, declaration)) == 1 && numel(strfind(source, anchor)) == 1, ...
    'Update the front-end channel capture anchors for link_fx_run.m.');
source = strrep(source, declaration, 'function out = capture_frontend_channel(cfg)');
source = strrep(source, anchor, sprintf([ ...
    '    out((txIdx-1)*nSamp + (1:nSamp), 1) = chanWave;\n' ...
    '    if txIdx == 2, return; end\n%s'], anchor));
file = fopen(fullfile(outDir, 'capture_frontend_channel.m'), 'wt');
assert(file >= 0, 'Could not create channel capture function.');
fprintf(file, '%s', source);
fclose(file);
addpath(linkFxDir, outDir);
for scenario = ["awgn", "qs"]
    if scenario == "awgn"
        overrides = struct('channelMode', 'awgn', 'EbNoDb', 2, ...
            'powerProfileFn', @(t) 10 * (t >= 0.005 & t < 0.020) - 10 * (t >= 0.020 & t < 0.035));
    else
        overrides = struct('channelMode', 'quasi_static', 'EbNoDb', 15, 'pathDelays', [2; 7]);
    end
    overrides.startupFrames = 1;
    overrides.measureFrames = 1;
    overrides.runGenie = false;
    overrides.fixed = struct('Tx', true, 'TxFIR', true);
    cfg = link_fx_config(overrides);
    wave = capture_frontend_channel(cfg);
    save(fullfile(outDir, scenario + ".mat"), 'wave');
end
end
