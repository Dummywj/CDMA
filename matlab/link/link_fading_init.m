function state = link_fading_init(cfg)
% Initialize continuous stratified sum-of-sinusoids Jakes/Clarke Rayleigh fading state.
% Each path is an independent zero-mean complex Gaussian process with average power
% cfg.pathPowers(k) and autocorrelation P_k * J0(2*pi*fD*dt).
numPaths = numel(cfg.pathDelays);
state = struct();
state.mode = cfg.channelMode;
state.numPaths = numPaths;
state.pathPowers = cfg.pathPowers(:);
state.dopplerHz = cfg.dopplerHz;
state.sampleRate = cfg.chipRate * cfg.samplesPerChip;
state.stepSamples = cfg.fadingUpdateChips * cfg.samplesPerChip;
state.sampleIndex = 0;

if strcmp(cfg.channelMode, 'quasi_static')
    state.M = 0;
    state.omega = zeros(numPaths, 0);
    state.phi = zeros(numPaths, 0);
    if isfield(cfg, 'staticH') && ~isempty(cfg.staticH)
        state.lastGridH = reshape(cfg.staticH, 1, numPaths);
    else
        stream = RandStream('mt19937ar', 'Seed', cfg.seed + 500000);
        z = complex(randn(stream, 1, numPaths), randn(stream, 1, numPaths));
        state.lastGridH = sqrt(state.pathPowers(:).' / 2) .* z;
    end
    return
end

if strcmp(cfg.channelMode, 'awgn') || cfg.dopplerHz == 0
    state.M = 0;
    state.omega = zeros(numPaths, 0);
    state.phi = zeros(numPaths, 0);
    state.lastGridH = sqrt(state.pathPowers(:).');
    return
end

M = cfg.fadingSinusoids;
stream = RandStream('mt19937ar', 'Seed', cfg.seed + 500000);
state.M = M;
state.omega = zeros(numPaths, M);
state.phi = zeros(numPaths, M);
for k = 1:numPaths
    % Stratified uniform angles of arrival over [0, 2*pi) give accurate J0 autocorrelation
    % even on a single long realisation, with independent random phases per sinusoid.
    u = rand(stream, 1, M);
    alpha = (2*pi / M) * ((0:M-1) + u);
    state.omega(k, :) = 2*pi * cfg.dopplerHz * cos(alpha);
    state.phi(k, :) = 2*pi * rand(stream, 1, M);
end

% Evaluate initial grid point at t = 0 so block-to-block interpolation is continuous.
state.lastGridH = eval_sos(state, 0);
end

function h = eval_sos(state, tCol)
% Evaluate SoS fading at column vector of times tCol (N x 1) -> returns N x numPaths.
numPaths = state.numPaths;
h = complex(zeros(numel(tCol), numPaths));
scale = sqrt(state.pathPowers / state.M);
for k = 1:numPaths
    arg = tCol * state.omega(k, :) + state.phi(k, :);
    h(:, k) = scale(k) * sum(exp(1j * arg), 2);
end
end
