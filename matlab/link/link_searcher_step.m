function [state, info] = link_searcher_step(rxFrame, chipStart, state, cfg)
% Periodic background pilot-correlation Searcher on composite MF output,
% with IIR averaged energy profile and lock/unlock/hysteresis finger manager.
osr = cfg.samplesPerChip;
Nc = cfg.searcherNc;
M = cfg.searcherM;
N = Nc * M;
delays = (cfg.searchMinDelaySamples:cfg.searchMaxDelaySamples).';
numDelays = numel(delays);

% Reference pilot PN sequence aligned to chipStart (Walsh 0 = all +1).
pnIdx = mod(chipStart + (0:N-1).', numel(cfg.shortPn)) + 1;
ref = conj(cfg.shortPn(pnIdx));

instEnergy = zeros(numDelays, 1);
for d = 1:numDelays
    tau = delays(d);
    seg = rxFrame(tau + 1 : osr : tau + N*osr);
    z = sum(reshape(seg .* ref, Nc, M), 1);
    instEnergy(d) = sum(real(z).^2 + imag(z).^2);
end

% Update averaged energy profile (exact running mean at startup, then IIR).
state.sweepCount = state.sweepCount + 1;
alpha = max(cfg.searchAvgBeta, 1 / state.sweepCount);
if state.sweepCount == 1
    state.avgEnergy = instEnergy;
else
    state.avgEnergy = (1 - alpha) * state.avgEnergy + alpha * instEnergy;
end

E = state.avgEnergy;
minSep = cfg.minPathSeparationSamples;

% Find top-2 separated peaks and off-peak noise floor.
[peak1, i1] = max(E);
d1 = delays(i1);
avail = abs(delays - d1) >= minSep;
cand2 = E;
cand2(~avail) = -inf;
[peak2, i2] = max(cand2);
if ~isfinite(peak2)
    i2 = i1;
    peak2 = peak1;
end
d2 = delays(i2);

floorMask = avail & (abs(delays - d2) >= minSep);
assert(any(floorMask), 'Search window must contain off-peak delays.');
noiseFloor = max(mean(E(floorMask)), eps);
r1 = peak1 / noiseFloor;
r2 = peak2 / noiseFloor;

if cfg.maxFingers == 1
    candDelays = d1;
    candRatios = r1;
    candEnergies = peak1;
else
    candDelays = [d1; d2];
    candRatios = [r1; r2];
    candEnergies = [peak1; peak2];
end

% Finger manager: maintain current fingers with unlock threshold and reassignment hysteresis.
prevDelays = state.fingerDelays;
prevActive = state.fingerActive;
newDelays = prevDelays;
newActive = prevActive;
delayToIdx = @(dVal) dVal - cfg.searchMinDelaySamples + 1;

% Step 1: check unlock and same-cluster peak refinement for existing active fingers.
for f = 1:cfg.maxFingers
    if ~newActive(f), continue; end
    curE = E(delayToIdx(newDelays(f)));
    if curE / noiseFloor < cfg.unlockThreshold
        newActive(f) = false;
        continue
    end
    % If a top candidate is in the same cluster (< minSep), refine onto the true
    % mainlobe peak using a small hysteresis (5%) to prevent +/-1 sample jitter.
    for c = 1:numel(candDelays)
        if abs(candDelays(c) - newDelays(f)) < minSep && candDelays(c) ~= newDelays(f)
            if candEnergies(c) > 1.05 * curE
                newDelays(f) = candDelays(c);
            end
            break
        end
    end
end

% Step 2: drop weaker finger if two active fingers became too close.
if cfg.maxFingers == 2 && all(newActive) && abs(newDelays(1) - newDelays(2)) < minSep
    if E(delayToIdx(newDelays(1))) >= E(delayToIdx(newDelays(2)))
        newActive(2) = false;
    else
        newActive(1) = false;
    end
end

% Step 3: assign uncovered qualifying candidates (ratio >= lockThreshold).
for c = 1:numel(candDelays)
    if candRatios(c) < cfg.lockThreshold, continue; end
    dc = candDelays(c);
    covered = false;
    for f = 1:cfg.maxFingers
        if newActive(f) && abs(newDelays(f) - dc) < minSep
            covered = true;
            break
        end
    end
    if covered, continue; end

    freeSlot = find(~newActive, 1, 'first');
    if ~isempty(freeSlot)
        newDelays(freeSlot) = dc;
        newActive(freeSlot) = true;
    else
        % Replace weakest active finger if new candidate exceeds it by hysteresis factor.
        activeE = zeros(cfg.maxFingers, 1);
        for f = 1:cfg.maxFingers
            activeE(f) = E(delayToIdx(newDelays(f)));
        end
        [minE, weakSlot] = min(activeE);
        if candEnergies(c) > cfg.reassignHysteresis * minE
            newDelays(weakSlot) = dc;
        end
    end
end

changed = (newActive ~= prevActive) | (newActive & (newDelays ~= prevDelays));
state.fingerDelays = newDelays;
state.fingerActive = newActive;
state.fingerChanged = changed;

info = struct('instEnergy', instEnergy, 'avgEnergy', E, 'noiseFloor', noiseFloor, ...
    'ratios', [r1; r2], 'peaks', [d1; d2], 'fingerDelays', newDelays, ...
    'fingerActive', newActive, 'fingerChanged', changed);
end
