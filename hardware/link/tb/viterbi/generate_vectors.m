function generate_vectors()
% Export rake.soft integer codes, vit.soft codes, and MATLAB payload bits.
root = getenv('CDMA_VIT_ROOT');
output = getenv('CDMA_VIT_VECTORS');
addpath(fullfile(root, 'matlab', 'link_fx'));
widthPath = getenv('CDMA_VIT_WIDTHS');
table = jsondecode(fileread(widthPath));
cfg = link_fx_config(struct('widthTable', widthPath, 'allFixed', true));
assert(cfg.vit.scale == 1 && strcmp(cfg.vit.normalization, 'minimum') && ...
    ~isempty(cfg.vit.depth), 'RTL tables require scale=1, minimum normalization, and a depth.');

fid = fopen(output, 'wt');
assert(fid ~= -1, 'Cannot open vector file: %s', output);
cleanup = onCleanup(@() fclose(fid)); %#ok<NASGU>

% Exercise state reinitialization, both traceback anchors, clipping, exact half
% ties, saturation at rake.soft, and a zero-output frame.
fmt = cfg.fx.nodes.rake_soft;
testLength = [192, 96, 48, 33, 19, 1, 96];
testPayload = [184, 96, 40, 33, 0, 1, 96];
testTerminated = logical([1, 0, 1, 0, 1, 0, 1]);
rng(101, 'twister');
for j = 1:numel(testLength)
    nTotal = testLength(j);
    directed = cfg;
    directed.trafficPermutation = (2*nTotal:-1:1).';
    directed.rateRepetition = 1;
    directed.tailBits = testTerminated(j);
    centerStep = pow2(1, -cfg.vit.shift);
    stimuli = centerStep * (2^cfg.vit.q) * randn(2*nTotal, 1);
    unit = pow2(1, -fmt.F);
    edge = [0; unit; -unit; centerStep; centerStep + unit; centerStep - unit; ...
        -centerStep; -centerStep + unit; -centerStep - unit];
    rail = pow2(1, fmt.W-fmt.F-1);
    guard = min(rail, pow2(1, 51-cfg.vit.shift));
    edge = [edge; -guard; guard-unit];
    stimuli = min(max(stimuli, -guard), guard-unit);
    stimuli(1:min(numel(edge), numel(stimuli))) = edge(1:min(numel(edge), numel(stimuli)));
    if j >= 6
        stimuli(:) = 0;
    end
    [bits, soft] = link_fx_decode_frame(flipud(stimuli), nTotal, testPayload(j), directed);
    write_frame(sprintf('directed_%d', j), soft, bits, directed);
end

isWide = strcmp(table.name, 'wide_f1');
if isWide
    awgnCases = [9600, 0.5, 20; 9600, 2, 1; 9600, 3.5, 1; 4800, 2, 1; 2400, 2, 1];
    qsCases = [9600, 7, 0.2; 9600, 7.5, 0.5; 2400, 7, 3];
else
    awgnCases = [9600, 2, 1];
    qsCases = [2400, 7.5, 1];
end

for j = 1:size(awgnCases, 1)
    run_link(struct('channelMode', 'awgn', 'trafficRate', awgnCases(j, 1), ...
        'EbNoDb', awgnCases(j, 2), 'measureFrames', awgnCases(j, 3)), ...
        sprintf('AWGN_%d_%g', awgnCases(j, 1), awgnCases(j, 2)));
end
for j = 1:size(qsCases, 1)
    h = qsCases(j, 3);
    run_link(struct('channelMode', 'quasi_static', 'trafficRate', qsCases(j, 1), ...
        'pathDelays', [2; qsCases(j, 2)], 'staticH', h*[1; 0.48 + 0.36i], ...
        'EbNoDb', 15, 'measureFrames', 1), ...
        sprintf('QS_%d_%g', qsCases(j, 1), qsCases(j, 2)));
end

    function run_link(overrides, label)
        overrides.widthTable = widthPath;
        % Only the Rake and Viterbi formats affect this module-level comparison.
        % Keep every stage fixed for the baseline and use fixed Rake/Viterbi
        % on the narrow sweeps so upstream saturation cannot suppress vectors.
        overrides.allFixed = isWide;
        overrides.fixed = struct('Rake', true, 'Viterbi', true);
        overrides.recordSoftAll = true;
        overrides.recordProbes = true;
        % Narrow tables only need a frame after the first reacquisition.
        overrides.startupFrames = 2 + 3*isWide;
        overrides.runGenie = false;
        linkCfg = link_fx_config(overrides);
        out = link_fx_run(linkCfg);
        frameSoft = out.softAllStore;
        vitCfg = linkCfg.vit;
        vitCfg.mode = 'fixed';
        vitCfg.terminated = linkCfg.tailBits;
        vitCfg.depth = min(vitCfg.depth, size(frameSoft, 1)/2);
        expected = vit_decode(frameSoft, vitCfg);
        expected = expected(1:numel(out.probes.decBits), :);
        assert(isequal(expected(:, 1), out.probes.decBits), 'Link probe mismatch for %s', label);
        if strcmp(label, 'AWGN_9600_0.5')
            assert(nnz(expected ~= out.txBitsMeasStore) > 0, 'Low-SNR vectors need bit errors.');
        end
        for frame = 1:size(frameSoft, 2)
            write_frame(sprintf('%s_%d', label, frame), frameSoft(:, frame), expected(:, frame), linkCfg);
        end
    end

    function write_frame(label, soft, bits, frameCfg)
        code = fx_quant((2^frameCfg.vit.q - 1)/2 - pow2(soft, frameCfg.vit.shift), ...
            fx_fmt(frameCfg.vit.q, 0, 'signed', false), 'vit.soft');
        fprintf(fid, '%s %d %d %d\n', label, numel(soft)/2, numel(bits), frameCfg.tailBits);
        fprintf(fid, '%.0f %.0f\n', [pow2(soft(:), fmt.F), code(:)].');
        fprintf(fid, '%d\n', bits);
    end
end
