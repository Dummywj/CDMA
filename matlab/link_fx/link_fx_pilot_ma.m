function [hHat, maState, maAccMax] = link_fx_pilot_ma(yIn, sIn, actIn, maState, cfg)
% Streaming symmetric MA pilot filter (L=127, D=63) using two running accumulators
% and a 7-bit right shift (/128) in hardware-friendly/fixed mode.
% Receives a block of nSyms symbols (yIn: nSyms x maxF, sIn: nSyms x maxF, actIn: nSyms x maxF)
% and outputs hHat aligned to D symbols earlier (after initial D-symbol preload).
% Also supports legacy float 'ma_sym' (exact mean(sameSeg)) when hwFriendly=false & ~fixed.Pilot.
[nIn, maxF] = size(yIn);
L = cfg.pilotFilterLen;
D = (L - 1) / 2;
shiftBits = ceil(log2(L)); % 7 for L=127 (divide by 128)
useFx = cfg.fixed.Pilot;

if isempty(maState)
    maState = struct();
    maState.L = L;
    maState.D = D;
    maState.filled = 0;
    maState.bufS = -ones(L, maxF);
    maState.activeSeg = -ones(1, maxF);
    maState.nextSeg = -ones(1, maxF);
    if useFx
        fSym = fixed_fmt(cfg, 'pilot.sym',   cfg.fx.signal);
        fAcc = fixed_fmt(cfg, 'pilot.maAcc', cfg.fx.acc);
        maState.bufYq = complex(zeros(L, maxF));
        maState.accActiveQ = complex(zeros(1, maxF));
        maState.accNextQ = complex(zeros(1, maxF));
        maState.fSym = fSym;
        maState.fAcc = fAcc;
    else
        maState.bufY = complex(zeros(L, maxF));
        maState.accActive = complex(zeros(1, maxF));
        maState.accNext = complex(zeros(1, maxF));
    end
end

hHat = complex(zeros(0, maxF));
maAccMax = 0;

if useFx
    fSym = fixed_fmt(cfg, 'pilot.sym',   cfg.fx.signal);
    fAcc = fixed_fmt(cfg, 'pilot.maAcc', cfg.fx.acc);
    fOut = fixed_fmt(cfg, 'pilot.hHat',  cfg.fx.signal);
    yInFx = fx_node(yIn, fSym, 'pilot.sym');
    % Proven overflow-free integer fast path when binary points match (bit-exact with fx_strict).
    maxPrevQ = max([abs(real(maState.bufYq(:))); abs(imag(maState.bufYq(:))); 0]);
    symBound = max(yInFx.bound, maxPrevQ);
    canFastAcc = ~fx_strict() && ~fx_trace('enabled') && fAcc.F == fSym.F && fAcc.signed ...
        && (L * symBound < min(2^(fAcc.W - 1), 2^53));
    outList = complex(zeros(nIn, maxF));
    accOutQ = complex(zeros(nIn, maxF));
    accOutMask = false(nIn, maxF);
    nOut = 0;
    accOps = 0;
    for t = 1:nIn
        maState.filled = maState.filled + 1;
        emit = (maState.filled > D);
        if emit, nOut = nOut + 1; end
        for f = 1:maxF
            if actIn(t, f)
                yCurQ = yInFx.q(t, f);
                sCur = sIn(t, f);
            else
                yCurQ = complex(0, 0);
                sCur = -1;
            end
            yOutQ = maState.bufYq(1, f);
            sOut = maState.bufS(1, f);
            maState.bufYq(1:L-1, f) = maState.bufYq(2:L, f);
            maState.bufYq(L, f) = yCurQ;
            maState.bufS(1:L-1, f) = maState.bufS(2:L, f);
            maState.bufS(L, f) = sCur;

            cSeg = maState.bufS(D + 1, f);
            if cSeg ~= maState.activeSeg(f)
                if cSeg >= 0 && cSeg == maState.nextSeg(f)
                    maState.accActiveQ(f) = maState.accNextQ(f);
                else
                    maState.accActiveQ(f) = complex(0, 0);
                end
                maState.activeSeg(f) = cSeg;
                maState.accNextQ(f) = complex(0, 0);
                maState.nextSeg(f) = -1;
            end

            if maState.activeSeg(f) >= 0 && sOut == maState.activeSeg(f)
                if canFastAcc
                    maState.accActiveQ(f) = maState.accActiveQ(f) - yOutQ;
                    accOps = accOps + 1;
                else
                    aFx = fx_sub(fx_value(maState.accActiveQ(f), fAcc), fx_value(yOutQ, fSym), fAcc, 'pilot.maAcc');
                    maState.accActiveQ(f) = aFx.q;
                end
            end

            if sCur >= 0
                if sCur == maState.activeSeg(f)
                    if canFastAcc
                        maState.accActiveQ(f) = maState.accActiveQ(f) + yCurQ;
                        accOps = accOps + 1;
                    else
                        yCur = fx_value(yCurQ, fSym, yInFx.bound);
                        aFx = fx_add(fx_value(maState.accActiveQ(f), fAcc), yCur, fAcc, 'pilot.maAcc');
                        maState.accActiveQ(f) = aFx.q;
                    end
                else
                    if sCur ~= maState.nextSeg(f)
                        maState.accNextQ(f) = complex(0, 0);
                        maState.nextSeg(f) = sCur;
                    end
                    if canFastAcc
                        maState.accNextQ(f) = maState.accNextQ(f) + yCurQ;
                        accOps = accOps + 1;
                    else
                        yCur = fx_value(yCurQ, fSym, yInFx.bound);
                        nFx = fx_add(fx_value(maState.accNextQ(f), fAcc), yCur, fAcc, 'pilot.maAcc');
                        maState.accNextQ(f) = nFx.q;
                    end
                end
            end

            if emit && maState.activeSeg(f) >= 0
                accOutQ(nOut, f) = maState.accActiveQ(f);
                accOutMask(nOut, f) = true;
            end
        end
    end
    if nOut > 0
        activeQ = accOutQ(1:nOut, :);
        if cfg.recordRanges && any(accOutMask(1:nOut, :), 'all')
            dAcc = double(fx_value(activeQ(accOutMask(1:nOut, :)), fAcc));
            maAccMax = max(max(abs(real(dAcc))), max(abs(imag(dAcc))));
        end
        hFx = fx_shift(fx_value(activeQ, fAcc), -shiftBits, fOut, 'pilot.hHat');
        outList(1:nOut, :) = double(hFx) .* accOutMask(1:nOut, :);
    end
    hHat = outList(1:nOut, :);
else
    % Float hardware-friendly two-accumulator streaming MA (/128).
    invScale = 2^(-shiftBits);
    outList = complex(zeros(nIn, maxF));
    nOut = 0;
    for t = 1:nIn
        maState.filled = maState.filled + 1;
        emit = (maState.filled > D);
        if emit, nOut = nOut + 1; end
        for f = 1:maxF
            if actIn(t, f)
                yCur = yIn(t, f);
                sCur = sIn(t, f);
            else
                yCur = complex(0, 0);
                sCur = -1;
            end
            yOut = maState.bufY(1, f);
            sOut = maState.bufS(1, f);
            maState.bufY(1:L-1, f) = maState.bufY(2:L, f);
            maState.bufY(L, f) = yCur;
            maState.bufS(1:L-1, f) = maState.bufS(2:L, f);
            maState.bufS(L, f) = sCur;

            cSeg = maState.bufS(D + 1, f);
            if cSeg ~= maState.activeSeg(f)
                if cSeg >= 0 && cSeg == maState.nextSeg(f)
                    maState.accActive(f) = maState.accNext(f);
                else
                    maState.accActive(f) = complex(0, 0);
                end
                maState.activeSeg(f) = cSeg;
                maState.accNext(f) = complex(0, 0);
                maState.nextSeg(f) = -1;
            end

            if maState.activeSeg(f) >= 0 && sOut == maState.activeSeg(f)
                maState.accActive(f) = maState.accActive(f) - yOut;
            end

            if sCur >= 0
                if sCur == maState.activeSeg(f)
                    maState.accActive(f) = maState.accActive(f) + yCur;
                else
                    if sCur ~= maState.nextSeg(f)
                        maState.accNext(f) = complex(0, 0);
                        maState.nextSeg(f) = sCur;
                    end
                    maState.accNext(f) = maState.accNext(f) + yCur;
                end
            end

            if emit
                if maState.activeSeg(f) >= 0
                    if cfg.recordRanges
                        maAccMax = max(maAccMax, max(abs(real(maState.accActive(f))), abs(imag(maState.accActive(f)))));
                    end
                    outList(nOut, f) = maState.accActive(f) * invScale;
                else
                    outList(nOut, f) = complex(0, 0);
                end
            end
        end
    end
    hHat = outList(1:nOut, :);
end
end
