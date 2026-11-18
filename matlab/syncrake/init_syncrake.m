function cfg = init_syncrake(overrides)
% Initialize the floating-point synchronization and two-path Rake model.
% Optional scalar struct overrides inputs; derived sample sizes are refreshed.
addpath(fileparts(mfilename('fullpath')));
addpath(fullfile(fileparts(mfilename('fullpath')),'..','fixed'));
if nargin < 1, overrides = struct(); end
assert(isstruct(overrides) && isscalar(overrides), 'Overrides must be a scalar struct.');
cfg = [];
fromPrevious = false;
if evalin('base', "exist('cfg','var')")
    previous = evalin('base','cfg');
    required = {'modelVersion','chipRate','batchSeconds','chipsPerBatch', ...
        'payloadPerFrame','framesPerBatch','pilotAmplitude','syncAmplitude', ...
        'trafficAmplitude','EbNoDb','noiseEnabled','seed','noiseSeedOffset', ...
        'trellis','pn', ...
        'trafficWalsh','syncWalsh','trafficPermutation','syncPermutation', ...
        'pathDelays','pathGains','maxPathDelay','rxChips','samplesPerChip', ...
        'matchFilterTaps','matchFilterGroupDelay','searchMinDelay', ...
        'searchMaxDelay','searchLength','minPathSeparation','peakToFloorThreshold'};
    if isstruct(previous) && isscalar(previous) && ...
            all(isfield(previous,required)) && previous.modelVersion == 2
        cfg = previous;
        fromPrevious = true;
    end
end
if isempty(cfg)
    cfg = struct();
    cfg.modelVersion = 2;
    cfg.chipRate = 1228800;
    cfg.batchSeconds = 0.08;
    cfg.chipsPerBatch = 98304;
    cfg.payloadPerFrame = 192;
    cfg.framesPerBatch = 4;
    cfg.pilotAmplitude = 0.5;
    cfg.syncAmplitude = 0.25;
    cfg.trafficAmplitude = 1;
    cfg.EbNoDb = 4;
    cfg.noiseEnabled = true;
    cfg.seed = 20261018;
    % Added to the noise seed; run_syncrake sets a distinct value per Eb/N0 point.
    cfg.noiseSeedOffset = 0;
    cfg.trellis = poly2trellis(9, [753 561]);
    cfg.pn = repmat(short_pn(), 3, 1);
    H = hadamard(64);
    cfg.trafficWalsh = H(2,:).';
    cfg.syncWalsh = H(33,:).';
    cfg.trafficPermutation = bro(384, 6, 6);
    cfg.syncPermutation = bro(128, 7, 1);

    % Fixed two-path AWGN test channel for the first Rake implementation.
    cfg.pathDelays = [2; 7];
    cfg.pathGains = [1; 0.6 * exp(1j*0.35)];
    cfg.maxPathDelay = max(cfg.pathDelays);

    % Original chip-rate mode remains the default.
    cfg.shaping = false;

    cfg.searchMinDelay = 0;
    cfg.searchMaxDelay = 12;
    % Keep enough trailing samples for every candidate delay tested by Searcher.
    cfg.rxChips = cfg.chipsPerBatch + cfg.searchMaxDelay;
    % Correlate the weak sync channel over the full batch. An 8192-chip window
    % left the second path only about 2 noise std above the floor, so Searcher
    % picked a wrong delay in 15-48% of batches between 2 and 6 dB.
    cfg.searchLength = cfg.chipsPerBatch;
    cfg.minPathSeparation = 2;
    % A path is accepted when its correlation peak exceeds this multiple of the
    % noise floor, measured as the mean metric of delays away from both peaks.
    cfg.peakToFloorThreshold = 4;
end
if ~isfield(cfg,'shaping'), cfg.shaping = false; end
% The streaming receiver is the default reference.  Legacy whole-batch
% processing remains available with cfg.streaming=false.
if ~isfield(cfg,'streaming'), cfg.streaming = ~fromPrevious; end
if ~isfield(cfg,'forceIntegerChipTiming'), cfg.forceIntegerChipTiming = false; end
if ~isfield(cfg,'searcherMode'), cfg.searcherMode = 'legacy'; end
if ~isfield(cfg,'searcherNc'), cfg.searcherNc = 2048; end
if ~isfield(cfg,'searcherM'), cfg.searcherM = 48; end
if ~isfield(cfg,'searcherThreshold'), cfg.searcherThreshold = 2; end
names = fieldnames(overrides);
for k = 1:numel(names)
    cfg.(names{k}) = overrides.(names{k});
end
% The old reference used an unnormalised composite waveform.  The streaming
% reference normalises the pilot/sync/traffic composite while retaining Eb as
% traffic-only energy per payload bit.
if ~isfield(cfg,'txScale') || isempty(cfg.txScale)
    if cfg.streaming
        cfg.txScale = 1/sqrt(1 + cfg.pilotAmplitude^2 + cfg.syncAmplitude^2);
    else
        cfg.txScale = 1;
    end
end
if ~cfg.streaming && ~isfield(overrides,'txScale')
    cfg.txScale = 1;
end
if ~isfield(cfg,'adcHook') || isempty(cfg.adcHook), cfg.adcHook = []; end
if ~isfield(cfg,'agcBlockSamples'), cfg.agcBlockSamples = 1024; end
if ~isfield(cfg,'agcTargetPower'), cfg.agcTargetPower = 1; end
if ~isfield(cfg,'agcStepDb'), cfg.agcStepDb = 0.5; end
if ~isfield(cfg,'agcMinGainDb'), cfg.agcMinGainDb = -24; end
if ~isfield(cfg,'agcMaxGainDb'), cfg.agcMaxGainDb = 24; end
if ~isfield(cfg,'agcMode'), cfg.agcMode = 'closed'; end
if ~isfield(cfg,'agcHoldAfterPrefix'), cfg.agcHoldAfterPrefix = true; end
if ~isfield(cfg,'pilotEstimatorWindow'), cfg.pilotEstimatorWindow = 16384; end
if ~isfield(cfg,'pilotEstimatorRegion'), cfg.pilotEstimatorRegion = 'pilot'; end
if ~isfield(cfg,'hMode'), cfg.hMode = 'streaming'; end
if ~isfield(cfg,'streamingPrefixChips')
    cfg.streamingPrefixChips = cfg.searcherNc*cfg.searcherM + 16384 + 4096;
end
if ~isfield(cfg,'agcWarmupChips'), cfg.agcWarmupChips = 16384; end
minimumPrefix = cfg.agcWarmupChips + cfg.searcherNc*cfg.searcherM;
if ~isfield(overrides,'streamingPrefixChips') && cfg.streamingPrefixChips < minimumPrefix
    cfg.streamingPrefixChips = minimumPrefix + 4096;
end
cfg = fixed_config(cfg);
assert(isscalar(cfg.shaping) && ismember(cfg.shaping,[false true]), ...
    'cfg.shaping must be a logical scalar.');
assert(isscalar(cfg.forceIntegerChipTiming) && ...
    ismember(cfg.forceIntegerChipTiming,[false true]), ...
    'cfg.forceIntegerChipTiming must be a logical scalar.');
assert(ismember(cfg.searcherMode,{'legacy','hw'}));
validateattributes(cfg.searcherNc,{'numeric'},{'scalar','integer','positive'});
validateattributes(cfg.searcherM,{'numeric'},{'scalar','integer','positive'});
assert(mod(cfg.searcherNc,64)==0);
if strcmp(cfg.searcherMode,'hw')
    assert(cfg.searcherNc*cfg.searcherM<=cfg.searchLength);
end
assert(ismember(cfg.searcherThreshold,[1 2 3 4 6 8 12 16 24 32]));
assert(isscalar(cfg.streaming) && ismember(cfg.streaming,[false true]));
assert(isscalar(cfg.txScale) && isfinite(cfg.txScale) && cfg.txScale>0);
assert(isscalar(cfg.streamingPrefixChips) && cfg.streamingPrefixChips >= cfg.searcherNc*cfg.searcherM);
assert(isscalar(cfg.agcWarmupChips) && cfg.agcWarmupChips >= 0 && ...
    cfg.streamingPrefixChips >= cfg.agcWarmupChips + cfg.searcherNc*cfg.searcherM);
assert(isscalar(cfg.pilotEstimatorWindow) && ...
    ismember(cfg.pilotEstimatorWindow,[2.^(0:20) 98304]));
assert(ismember(cfg.agcMode,{'closed','frozen'}));
assert(isscalar(cfg.agcHoldAfterPrefix) && ismember(cfg.agcHoldAfterPrefix,[false true]));
assert(ismember(cfg.pilotEstimatorRegion,{'pilot','prefixTail'}));
assert(ismember(cfg.hMode,{'streaming','ideal'}));
cfg.osr = 1 + 3*double(cfg.shaping);
cfg.samplesPerChip = cfg.osr;
cfg.matchFilterTaps = 1;
if cfg.shaping
    % IS-2000-2-A Table 2.1.3.1.13.1-1; see docs/pic/make_shaping_svg.py.
    half = [-0.025288315 -0.034167931 -0.035752323 -0.016733702 ...
        0.021602514 0.064938487 0.091002137 0.081894974 0.037071157 ...
        -0.021998074 -0.060716277 -0.051178658 0.007874526 0.084368728 ...
        0.126869306 0.094528345 -0.012839661 -0.143477028 -0.211829088 ...
        -0.140513128 0.094601918 0.441387140 0.785875640 1.0];
    h = [half fliplr(half)];
    cfg.matchFilterTaps = h / norm(h);
end
% This is the combined Tx/Rx delay, not the delay of either FIR alone.
cfg.matchFilterGroupDelay = numel(cfg.matchFilterTaps)-1;
validateattributes(cfg.pathDelays,{'numeric'},{'vector','real','finite','nonnegative'});
validateattributes(cfg.pathGains,{'numeric'},{'vector','finite','nonempty'});
assert(numel(cfg.pathDelays)==numel(cfg.pathGains) && ...
    ismember(numel(cfg.pathDelays),[1 2]), 'Configure one or two paths.');
validateattributes(cfg.searchMinDelay,{'numeric'},{'scalar','real','finite','nonnegative'});
validateattributes(cfg.searchMaxDelay,{'numeric'},{'scalar','real','finite','positive'});
validateattributes(cfg.minPathSeparation,{'numeric'},{'scalar','real','finite','positive'});
validateattributes(cfg.searchLength,{'numeric'},{'scalar','integer','positive','<=',cfg.chipsPerBatch});
assert(cfg.searchMinDelay < cfg.searchMaxDelay && ...
    all(cfg.pathDelays >= cfg.searchMinDelay & cfg.pathDelays <= cfg.searchMaxDelay), ...
    'Channel delays must lie inside the Searcher interval.');
% Public delay inputs remain in chips in both modes. Metadata is in samples.
cfg.pathDelaySamples = sample_delay(cfg.pathDelays(:),cfg.osr);
cfg.searchMinDelaySamples = sample_delay(cfg.searchMinDelay,cfg.osr);
cfg.searchMaxDelaySamples = sample_delay(cfg.searchMaxDelay,cfg.osr);
cfg.minPathSeparationSamples = sample_delay(cfg.minPathSeparation,cfg.osr);
cfg.maxPathDelay = max(cfg.pathDelays);
cfg.rxChips = cfg.chipsPerBatch + ceil(cfg.searchMaxDelay);
cfg.txSamples = cfg.chipsPerBatch*cfg.osr + cfg.matchFilterGroupDelay;
cfg.rxSamples = cfg.chipsPerBatch*cfg.osr + cfg.searchMaxDelaySamples;
% Retain the Tx tail and enough channel samples to remove the cascade delay.
cfg.channelSamples = cfg.rxSamples + cfg.matchFilterGroupDelay;
assignin('base', 'cfg', cfg);
end

function samples = sample_delay(chips,osr)
samples = chips*osr;
assert(all(abs(samples-round(samples)) < 1e-10), ...
    'Delay and separation inputs must be multiples of 1/cfg.samplesPerChip chips.');
samples = round(samples);
end

function p = bro(N, m, J)
v = floor((0:N-1)'/J);
b = zeros(N,1);
for k = 1:m
    b = 2*b + mod(v,2);
    v = floor(v/2);
end
p = 2^m * mod((0:N-1)',J) + b + 1;
assert(isequal(sort(p), (1:N)'));
end
