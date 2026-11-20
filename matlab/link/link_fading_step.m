function [hSamples, hSymbols, state] = link_fading_step(state, numSamples, samplesPerSymbol)
% Generate the next numSamples of continuous fading gains (numSamples x numPaths)
% and symbol-midpoint gains hSymbols ((numSamples/samplesPerSymbol) x numPaths).
numPaths = state.numPaths;
numSymbols = numSamples / samplesPerSymbol;

if strcmp(state.mode, 'awgn') || strcmp(state.mode, 'quasi_static') || state.dopplerHz == 0
    h0 = state.lastGridH(:).';
    hSamples = repmat(h0, numSamples, 1);
    hSymbols = repmat(h0, numSymbols, 1);
    state.sampleIndex = state.sampleIndex + numSamples;
    return
end

step = state.stepSamples;
assert(mod(numSamples, step) == 0, 'numSamples must be a multiple of fading stepSamples.');
numGrid = numSamples / step;

% Evaluate SoS at grid endpoints t_1 .. t_numGrid (in seconds), continuing from lastGridH.
gridIdx = state.sampleIndex + (1:numGrid).' * step;
tGrid = gridIdx / state.sampleRate;
hGridNew = complex(zeros(numGrid, numPaths));
scale = sqrt(state.pathPowers / state.M);
for k = 1:numPaths
    arg = tGrid * state.omega(k, :) + state.phi(k, :);
    hGridNew(:, k) = scale(k) * sum(exp(1j * arg), 2);
end

% Linearly interpolate from [lastGridH; hGridNew] onto every sample in the block.
hAll = [state.lastGridH; hGridNew]; % (numGrid+1) x numPaths
frac = (0:step-1).' / step;         % step x 1, sample 0 uses left endpoint
hSamples = complex(zeros(numSamples, numPaths));
for k = 1:numPaths
    left = hAll(1:numGrid, k).';    % 1 x numGrid
    diffH = (hAll(2:end, k) - hAll(1:numGrid, k)).';
    block = left + frac * diffH;    % step x numGrid
    hSamples(:, k) = block(:);
end

% Symbol-center channel gain for genie reference (midpoint of each 64-chip symbol).
midOffset = floor(samplesPerSymbol / 2) + 1;
hSymbols = hSamples(midOffset:samplesPerSymbol:numSamples, :);

state.lastGridH = hGridNew(end, :);
state.sampleIndex = state.sampleIndex + numSamples;
end
