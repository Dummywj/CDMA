function [state, info] = link_fx_searcher_step(rxFrame, pnPhase, state, cfg)
% Periodic background pilot-correlation Searcher & Finger Manager.
% Supports:
%   - legacy float mode (hwFriendly=false, fixed.Searcher=false)
%   - hardware-friendly float mode (hwFriendly=true, fixed.Searcher=false)
%   - bit-true fixed-point mode (fixed.Searcher=true)
% Uses parameterised Searcher window (Req 5b) and explicit pnPhase (Req 5a).
osr = cfg.samplesPerChip;
Nc = cfg.searcherNc;
M = cfg.searcherM;
N = Nc * M;
pnLen = numel(cfg.shortPn);

wStart = cfg.searchWindowStartSamples;
wLen = cfg.searchWindowLengthSamples;
delays = (wStart : wStart + wLen - 1).';
numDelays = numel(delays);

useFx = cfg.fixed.Searcher;
useHw = cfg.hwFriendly || useFx;

pnIdx = mod(pnPhase + (0:N-1).', pnLen) + 1;

if ~useHw
    % Exact legacy float Searcher (a9c75c0).
    ref = conj(cfg.shortPn(pnIdx));
    instEnergy = zeros(numDelays, 1);
    for d = 1:numDelays
        tau = delays(d);
        seg = rxFrame(tau + 1 : osr : tau + N*osr);
        z = sum(reshape(seg .* ref, Nc, M), 1);
        instEnergy(d) = sum(real(z).^2 + imag(z).^2);
    end
    state.sweepCount = state.sweepCount + 1;
    alpha = max(cfg.searchAvgBeta, 1 / state.sweepCount);
    if state.sweepCount == 1
        state.avgEnergy = instEnergy;
    else
        state.avgEnergy = (1 - alpha) * state.avgEnergy + alpha * instEnergy;
    end
    [state, info] = finger_manager_legacy(delays, instEnergy, state, cfg);
    return
end

% Hardware-friendly PN sign-combine: seg * (pnI - j*pnQ) = (I*pnI + Q*pnQ) + j*(Q*pnI - I*pnQ).
% Note: unscaled PN has |pn|^2 = 2; coherent sum is right-shifted by log2(Nc)=10 before squaring.
pnI = cfg.shortPnI(pnIdx);
pnQ = cfg.shortPnQ(pnIdx);
shiftCoh = round(log2(Nc));
assert(2^shiftCoh == Nc, 'searcherNc must be a power of 2 in hardware-friendly mode.');

recRanges = cfg.recordRanges;
cohMaxAbs = 0;
cohScaledMaxAbs = 0;

if useFx
    fIn  = fixed_fmt(cfg, 'search.input',      cfg.fx.signal);
    fDes = fixed_fmt(cfg, 'search.despread',   cfg.fx.signal);
    fCoh = fixed_fmt(cfg, 'search.cohAcc',     cfg.fx.acc);
    fScl = fixed_fmt(cfg, 'search.cohScaled',  cfg.fx.signal);
    fSq  = fixed_fmt(cfg, 'search.sq',         cfg.fx.energy);
    fEn  = fixed_fmt(cfg, 'search.instEnergy', cfg.fx.energy);
    fDif = fixed_fmt(cfg, 'search.iirDiff',    cfg.fx.energy);
    fStp = fixed_fmt(cfg, 'search.iirStep',    cfg.fx.energy);
    fAvg = fixed_fmt(cfg, 'search.avgEnergy',  cfg.fx.energy);
    fFlr = fixed_fmt(cfg, 'search.floorSum',   cfg.fx.energy);

    rxFx = fx_node(rxFrame, fIn, 'search.input');
    instQ = zeros(numDelays, 1);
    for d = 1:numDelays
        tau = delays(d);
        segIdx = tau + 1 : osr : tau + N*osr;
        segQ = rxFx.q(segIdx);
        segRe = fx_value(real(segQ), fIn, rxFx.bound);
        segIm = fx_value(imag(segQ), fIn, rxFx.bound);
        % Exact sign-flip + add/sub (no multiplier).
        p1 = fx_value(segRe.q .* pnI, fIn, rxFx.bound);
        p2 = fx_value(segIm.q .* pnQ, fIn, rxFx.bound);
        p3 = fx_value(segIm.q .* pnI, fIn, rxFx.bound);
        p4 = fx_value(segRe.q .* pnQ, fIn, rxFx.bound);
        desRe = fx_add(p1, p2, fDes, 'search.despread.re');
        desIm = fx_sub(p3, p4, fDes, 'search.despread.im');
        desFx = fx_value(complex(desRe.q, desIm.q), fDes, max(desRe.bound, desIm.bound));

        zCoh = fx_acc(reshape(desFx, Nc, M), fCoh, 'search.cohAcc', 1, 'fast');
        zScl = fx_shift(zCoh, -shiftCoh, fScl, 'search.cohScaled');
        if recRanges
            cohMaxAbs = max(cohMaxAbs, max(max(abs(real(double(zCoh)))), max(abs(imag(double(zCoh))))));
            cohScaledMaxAbs = max(cohScaledMaxAbs, max(max(abs(real(double(zScl)))), max(abs(imag(double(zScl))))));
        end
        eSeg = fx_abs2(zScl, fSq, 'search.sq');
        eTot = fx_acc(eSeg, fEn, 'search.instEnergy', 2, 'fast');
        instQ(d) = eTot.q;
    end
    instFx = fx_value(instQ, fEn);

    % Shift-schedule IIR energy averaging: E <- E + ((E_inst - E) >> s_k).
    state.sweepCount = state.sweepCount + 1;
    sIdx = min(state.sweepCount, numel(cfg.searchIirShifts));
    sh = cfg.searchIirShifts(sIdx);
    if state.sweepCount == 1
        avgFx = fx_quant(instFx, fAvg, 'search.avgEnergy');
    else
        prevFx = state.avgEnergyFx;
        diffFx = fx_sub(instFx, prevFx, fDif, 'search.iirDiff');
        stepFx = fx_shift(diffFx, -sh, fStp, 'search.iirStep');
        avgFx = fx_add(prevFx, stepFx, fAvg, 'search.avgEnergy');
    end
    state.avgEnergyFx = avgFx;
    state.avgEnergy = double(avgFx);

    % Cross-multiplied integer comparisons (zero division).
    Eq = avgFx.q;
    [state, info] = finger_manager_hw(delays, double(instFx), state.avgEnergy, Eq, fAvg, fFlr, true, state, cfg);
else
    % Hardware-friendly float reference (exact same algorithm in double).
    instEnergy = zeros(numDelays, 1);
    for d = 1:numDelays
        tau = delays(d);
        seg = rxFrame(tau + 1 : osr : tau + N*osr);
        desRe = real(seg) .* pnI + imag(seg) .* pnQ;
        desIm = imag(seg) .* pnI - real(seg) .* pnQ;
        zCoh = sum(reshape(complex(desRe, desIm), Nc, M), 1);
        zScl = zCoh * 2^(-shiftCoh);
        if recRanges
            cohMaxAbs = max(cohMaxAbs, max(max(abs(real(zCoh))), max(abs(imag(zCoh)))));
            cohScaledMaxAbs = max(cohScaledMaxAbs, max(max(abs(real(zScl))), max(abs(imag(zScl)))));
        end
        instEnergy(d) = sum(real(zScl).^2 + imag(zScl).^2);
    end
    state.sweepCount = state.sweepCount + 1;
    sIdx = min(state.sweepCount, numel(cfg.searchIirShifts));
    sh = cfg.searchIirShifts(sIdx);
    if state.sweepCount == 1
        state.avgEnergy = instEnergy;
    else
        state.avgEnergy = state.avgEnergy + (instEnergy - state.avgEnergy) * 2^(-sh);
    end
    [state, info] = finger_manager_hw(delays, instEnergy, state.avgEnergy, state.avgEnergy, [], [], false, state, cfg);
end

if recRanges
    info.cohMaxAbs = cohMaxAbs;
    info.cohScaledMaxAbs = cohScaledMaxAbs;
end
end

function [state, info] = finger_manager_hw(delays, instEnergy, E, Ecmp, fAvg, fFlr, isFx, state, cfg)
% Division-free finger manager using cross-multiplied dyadic threshold comparisons.
minSep = cfg.minPathSeparationSamples;
wStart = cfg.searchWindowStartSamples;

[peak1, i1] = max(Ecmp);
d1 = delays(i1);
avail = abs(delays - d1) >= minSep;
cand2 = Ecmp;
cand2(~avail) = -inf;
[peak2, i2] = max(cand2);
if ~isfinite(peak2)
    i2 = i1;
    peak2 = peak1;
end
d2 = delays(i2);

floorMask = avail & (abs(delays - d2) >= minSep);
assert(any(floorMask), 'Search window must contain off-peak delays.');
nFloor = nnz(floorMask);

if isFx
    flrFx = fx_acc(fx_value(Ecmp(floorMask), fAvg), fFlr, 'search.floorSum', 1, 'fast');
    sFloorCmp = flrFx.q;
    % Align comparison scale if floorSum has different F than avgEnergy.
    if fFlr.F ~= fAvg.F
        sFloorCmp = sFloorCmp * 2^(fAvg.F - fFlr.F);
    end
    noiseFloor = double(flrFx) / nFloor;
else
    sFloorCmp = sum(Ecmp(floorMask));
    noiseFloor = sFloorCmp / nFloor;
end

if cfg.maxFingers == 1
    candDelays = d1;
    candE = peak1;
else
    candDelays = [d1; d2];
    candE = [peak1; peak2];
end

prevDelays = state.fingerDelays;
prevActive = state.fingerActive;
newDelays = prevDelays;
newActive = prevActive;
delayToIdx = @(dVal) dVal - wStart + 1;

lockNum = cfg.searchLockNum;         lockDen = cfg.searchLockDen;
unlockNum = cfg.searchUnlockNum;     unlockDen = cfg.searchUnlockDen;
reassNum = cfg.searchReassignNum;    reassDen = cfg.searchReassignDen;
refNum = cfg.searchRefineNum;        refDen = cfg.searchRefineDen;

% Step 1: unlock and same-cluster refinement (cross-multiplied, zero division).
for f = 1:cfg.maxFingers
    if ~newActive(f), continue; end
    curE = Ecmp(delayToIdx(newDelays(f)));
    if unlockDen * nFloor * curE < unlockNum * sFloorCmp
        newActive(f) = false;
        continue
    end
    for c = 1:numel(candDelays)
        if abs(candDelays(c) - newDelays(f)) < minSep && candDelays(c) ~= newDelays(f)
            if refDen * candE(c) > refNum * curE
                newDelays(f) = candDelays(c);
            end
            break
        end
    end
end

% Step 2: drop weaker finger if two active fingers became too close.
if cfg.maxFingers == 2 && all(newActive) && abs(newDelays(1) - newDelays(2)) < minSep
    if Ecmp(delayToIdx(newDelays(1))) >= Ecmp(delayToIdx(newDelays(2)))
        newActive(2) = false;
    else
        newActive(1) = false;
    end
end

% Step 3: assign uncovered qualifying candidates (lockDen * nFloor * candE >= lockNum * sFloor).
for c = 1:numel(candDelays)
    if sFloorCmp <= 0
        if candE(c) <= 0, continue; end
    else
        if lockDen * nFloor * candE(c) < lockNum * sFloorCmp, continue; end
    end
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
        activeE = zeros(cfg.maxFingers, 1);
        for f = 1:cfg.maxFingers
            activeE(f) = Ecmp(delayToIdx(newDelays(f)));
        end
        [minE, weakSlot] = min(activeE);
        if reassDen * candE(c) > reassNum * minE
            newDelays(weakSlot) = dc;
        end
    end
end

changed = (newActive ~= prevActive) | (newActive & (newDelays ~= prevDelays));
state.fingerDelays = newDelays;
state.fingerActive = newActive;
state.fingerChanged = changed;

info = struct('instEnergy', instEnergy, 'avgEnergy', E, 'noiseFloor', noiseFloor, ...
    'floorSum', noiseFloor * nFloor, 'peaks', [d1; d2], ...
    'fingerDelays', newDelays, 'fingerActive', newActive, 'fingerChanged', changed);
end

function [state, info] = finger_manager_legacy(delays, instEnergy, state, cfg)
% Exact copy of a9c75c0 finger manager for bit-exact regression when hwFriendly=false.
E = state.avgEnergy;
minSep = cfg.minPathSeparationSamples;
wStart = cfg.searchWindowStartSamples;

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
    candDelays = d1; candRatios = r1; candEnergies = peak1;
else
    candDelays = [d1; d2]; candRatios = [r1; r2]; candEnergies = [peak1; peak2];
end

prevDelays = state.fingerDelays;
prevActive = state.fingerActive;
newDelays = prevDelays;
newActive = prevActive;
delayToIdx = @(dVal) dVal - wStart + 1;

for f = 1:cfg.maxFingers
    if ~newActive(f), continue; end
    curE = E(delayToIdx(newDelays(f)));
    if curE / noiseFloor < cfg.unlockThreshold
        newActive(f) = false;
        continue
    end
    for c = 1:numel(candDelays)
        if abs(candDelays(c) - newDelays(f)) < minSep && candDelays(c) ~= newDelays(f)
            if candEnergies(c) > 1.05 * curE
                newDelays(f) = candDelays(c);
            end
            break
        end
    end
end

if cfg.maxFingers == 2 && all(newActive) && abs(newDelays(1) - newDelays(2)) < minSep
    if E(delayToIdx(newDelays(1))) >= E(delayToIdx(newDelays(2)))
        newActive(2) = false;
    else
        newActive(1) = false;
    end
end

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
