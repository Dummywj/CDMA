function cfg = link_config(overrides)
% Initialize configuration for the continuous streaming floating-point CDMA link.
% Reuses PN, Walsh, trellis, interleaver, and IS-95 shaping taps from init_syncrake.
linkDir = fileparts(mfilename('fullpath'));
addpath(linkDir);
addpath(fullfile(linkDir, '..', 'syncrake'));
addpath(fullfile(linkDir, '..', 'fixed'));

if nargin < 1 || isempty(overrides), overrides = struct(); end
assert(isstruct(overrides) && isscalar(overrides), 'overrides must be a scalar struct.');

% Pull base IS-95 physical-layer constants from init_syncrake without mutating base cfg.
base = init_syncrake(struct('shaping', true, 'streaming', true, 'searcherMode', 'hw'));

cfg = struct();
% Base physical-layer parameters
cfg.chipRate = base.chipRate;                 % 1.2288 Mchip/s
cfg.samplesPerChip = base.samplesPerChip;     % 4 (IS-95 4x oversampling)
cfg.frameSeconds = 0.02;                      % 20 ms traffic frame
cfg.chipsPerFrame = 24576;                    % 1.2288e6 * 0.02
cfg.symbolsPerFrame = 384;                    % 24576 / 64
cfg.trafficRate = 9600;                       % 9600, 4800, or 2400 bit/s (code-symbol repetition 1/2/4x)
cfg.tailBits = true;                          % append 8 zero tail bits per 20 ms frame + terminated Viterbi
cfg.tailBitCount = 8;                         % 8 if tailBits else 0 (recomputed after overrides)
cfg.rateRepetition = 1;                       % 9600 / trafficRate (recomputed after overrides)
cfg.payloadPerFrame = base.payloadPerFrame - cfg.tailBitCount; % 184/88/40 (tail on) or 192/96/48 (off)
cfg.samplesPerFrame = cfg.chipsPerFrame * cfg.samplesPerChip; % 98304

% IS-98 relative channel amplitudes (pilot -7 dB, sync -16 dB, traffic -15.6 dB; single user, no paging/OCNS)
cfg.pilotAmplitude = 10^(8.6 / 20);           % 2.6915 (+8.6 dB vs traffic)
cfg.syncAmplitude = 10^(-0.4 / 20);           % 0.95499 (-0.4 dB vs traffic)
cfg.trafficAmplitude = 1.0;                   % 0 dB reference
cfg.txScale = 1 / sqrt(cfg.trafficAmplitude^2 + cfg.pilotAmplitude^2 + cfg.syncAmplitude^2);

cfg.trellis = base.trellis;
cfg.shortPn = short_pn();                     % 32768 chips
cfg.trafficWalsh = base.trafficWalsh;         % 64x1 (Walsh 1)
cfg.syncWalsh = base.syncWalsh;               % 64x1 (Walsh 32)
cfg.trafficPermutation = base.trafficPermutation; % 384x1
cfg.syncPermutation = base.syncPermutation;   % 128x1
cfg.matchFilterTaps = base.matchFilterTaps(:); % 48-tap unit-energy IS-95 FIR
cfg.matchFilterGroupDelay = numel(cfg.matchFilterTaps) - 1; % 47 samples (Tx+Rx combined)

% Precompute unit-amplitude 80 ms (98304-chip) sync waveform period (scaled by syncAmplitude after overrides)
syncBits = double(mod((0:95)' + floor((0:95)'/7), 2));
[~, st] = convenc(syncBits, cfg.trellis);
syncEnc = convenc(syncBits, cfg.trellis, st);
syncInt = reshape(repelem(syncEnc, 2), 128, 3);
syncInt = syncInt(cfg.syncPermutation, :);
syncWaveUnit = kron(repelem(1 - 2*syncInt(:), 4), cfg.syncWalsh); % 98304x1

% Channel configuration
cfg.channelMode = 'quasi_static';             % 'awgn', 'quasi_static', or 'rayleigh'
cfg.pathDelays = [2; 7];                      % chips (default 2-path integer geometry)
cfg.pathPowers = [1; 0.36];                   % normalized internally to sum to 1
cfg.staticH = [];                             % optional fixed complex gains for 'quasi_static'
cfg.speedKmh = 30;                            % mobile speed (km/h) for time-varying 'rayleigh'
cfg.carrierFreqHz = 800e6;                    % 800 MHz -> lambda = 0.375 m
cfg.wavelengthM = 3e8 / cfg.carrierFreqHz;    % 0.375 m
cfg.fadingSinusoids = 64;                     % stratified SoS sinusoids per path
cfg.fadingUpdateChips = 16;                   % evaluate SoS every 16 chips, linear interp to 4x
cfg.EbNoDb = 6;
cfg.noiseEnabled = true;
cfg.seed = 20261119;

% Simulation length
cfg.startupFrames = 5;                        % 100 ms startup excluded from BER
cfg.measureFrames = 50;                       % 1.0 s measured traffic (default smoke)

% Continuous AGC (never freezes unless freezeAgcAfterStartup is set for ablation)
cfg.agcBlockSamples = 1024;                   % 256 chips = 0.208 ms (96 blocks/frame)
cfg.agcTargetPower = 1.0;
cfg.agcStepDb = 0.5;
cfg.agcMinGainDb = -24;
cfg.agcMaxGainDb = 24;
cfg.adcHook = [];                             % optional ADC quantization hook
cfg.freezeAgcAfterStartup = false;            % ablation: freeze AGC after startupFrames
cfg.powerProfileFn = [];                      % optional @(tSec) large-scale power offset (dB)

% Periodic background Searcher & Finger Manager
cfg.searchMinDelay = 0;                       % chips
cfg.searchMaxDelay = 12;                      % chips
cfg.minPathSeparation = 2;                    % chips
cfg.searcherNc = 1024;                        % coherent chips (0.833 ms, multiple of 64)
cfg.searcherM = 24;                           % noncoherent segments per sweep (24576 chips = 20 ms)
cfg.searchPeriodFrames = 1;                   % run background sweep every N frames (20 ms)
cfg.searchAvgBeta = 0.15;                     % IIR forgetting factor for averaged energy (~133 ms)
cfg.lockThreshold = 1.6;                      % peak-to-floor energy ratio to lock (~7.5 sigma)
cfg.unlockThreshold = 1.35;                   % peak-to-floor energy ratio to drop (hysteresis)
cfg.reassignHysteresis = 1.25;                % new peak must exceed old finger by 1.25x (~1 dB)
cfg.maxFingers = 2;                           % 2-finger Rake (1 for single-path AWGN if desired)
cfg.freezeSearcherAfterStartup = false;       % ablation: stop re-searching after startupFrames

% Pilot channel estimator (tuned in L2.1: ma_sym L=127 minimizes worst-case loss across 3-100 km/h)
cfg.pilotFilterMode = 'ma_sym';               % 'ma_sym', 'ma', or 'iir'
cfg.pilotFilterLen = 127;                     % symbols (6.61 ms; must be odd for ma_sym)
cfg.pilotIirAlpha = 0.05;                     % one-pole IIR alpha (for mode 'iir')

% Reference & ablation switches (run on exact same realisation)
cfg.runGenie = true;                          % true delays + true h(t), unnormalized MRC
cfg.runFrozenH = false;                       % freeze tau & h at end of startup + normalized MRC
cfg.runNormMrc = false;                       % tracking hHat with per-symbol 1/sum(|hHat|^2) MRC

% Apply user overrides
names = fieldnames(overrides);
for k = 1:numel(names)
    cfg.(names{k}) = overrides.(names{k});
end

% Recompute rate-dependent, tail-bit, and amplitude-dependent parameters after overrides
assert(ismember(cfg.trafficRate, [9600, 4800, 2400]), ...
    'trafficRate must be 9600, 4800, or 2400 bit/s.');
assert(islogical(cfg.tailBits) && isscalar(cfg.tailBits), ...
    'tailBits must be a logical scalar.');
cfg.rateRepetition = round(9600 / cfg.trafficRate);
totalBitsPerFrame = round(base.payloadPerFrame / cfg.rateRepetition); % 192, 96, or 48
if cfg.tailBits
    cfg.tailBitCount = 8;                     % K-1 = 8 zero tail bits to flush K=9 encoder to state 0
else
    cfg.tailBitCount = 0;
end
cfg.payloadPerFrame = totalBitsPerFrame - cfg.tailBitCount; % 184/88/40 (on) or 192/96/48 (off)

assert(isscalar(cfg.pilotAmplitude) && cfg.pilotAmplitude > 0, 'pilotAmplitude must be positive.');
assert(isscalar(cfg.syncAmplitude) && cfg.syncAmplitude >= 0, 'syncAmplitude must be non-negative.');
assert(isscalar(cfg.trafficAmplitude) && cfg.trafficAmplitude > 0, 'trafficAmplitude must be positive.');
cfg.trafficAmplitudeEff = cfg.trafficAmplitude / sqrt(cfg.rateRepetition);
if ~isfield(overrides, 'txScale')
    cfg.txScale = 1 / sqrt(cfg.trafficAmplitudeEff^2 + cfg.pilotAmplitude^2 + cfg.syncAmplitude^2);
end
if ~isfield(overrides, 'syncWave')
    cfg.syncWave = cfg.syncAmplitude * syncWaveUnit;
end

% Mode-specific normalization and validation
if strcmp(cfg.channelMode, 'awgn')
    if ~isfield(overrides, 'pathDelays'), cfg.pathDelays = 2; end
    if ~isfield(overrides, 'pathPowers'), cfg.pathPowers = 1; end
end
assert(ismember(cfg.channelMode, {'awgn', 'quasi_static', 'rayleigh'}), ...
    'channelMode must be awgn, quasi_static, or rayleigh.');
cfg.pathDelays = cfg.pathDelays(:);
cfg.pathPowers = cfg.pathPowers(:);
assert(numel(cfg.pathDelays) == numel(cfg.pathPowers) && ~isempty(cfg.pathDelays));
assert(all(cfg.pathPowers > 0));
cfg.pathPowers = cfg.pathPowers / sum(cfg.pathPowers);
if ~isempty(cfg.staticH)
    assert(numel(cfg.staticH) == numel(cfg.pathDelays), ...
        'staticH must have one entry per path.');
end

cfg.wavelengthM = 3e8 / cfg.carrierFreqHz;
cfg.speedMs = cfg.speedKmh / 3.6;
cfg.dopplerHz = cfg.speedMs / cfg.wavelengthM;

osr = cfg.samplesPerChip;
cfg.pathDelaySamples = to_sample_delay(cfg.pathDelays, osr);
cfg.searchMinDelaySamples = to_sample_delay(cfg.searchMinDelay, osr);
cfg.searchMaxDelaySamples = to_sample_delay(cfg.searchMaxDelay, osr);
cfg.minPathSeparationSamples = to_sample_delay(cfg.minPathSeparation, osr);
assert(all(cfg.pathDelaySamples >= cfg.searchMinDelaySamples & ...
    cfg.pathDelaySamples <= cfg.searchMaxDelaySamples), ...
    'Path delays must lie inside the Searcher window.');

assert(mod(cfg.searcherNc, 64) == 0 && cfg.searcherNc * cfg.searcherM <= cfg.chipsPerFrame);
assert(mod(cfg.samplesPerFrame, cfg.agcBlockSamples) == 0);
assert(mod(cfg.chipsPerFrame, cfg.fadingUpdateChips) == 0);
assert(ismember(cfg.pilotFilterMode, {'ma_sym', 'ma', 'iir'}));
if strcmp(cfg.pilotFilterMode, 'ma_sym')
    assert(mod(cfg.pilotFilterLen, 2) == 1 && cfg.pilotFilterLen >= 1, ...
        'pilotFilterLen must be a positive odd integer for ma_sym.');
end
end

function samples = to_sample_delay(chips, osr)
samples = chips * osr;
assert(all(abs(samples - round(samples)) < 1e-10), ...
    'Delays must be multiples of 1/samplesPerChip chips.');
samples = round(samples);
end
