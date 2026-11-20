function [y, state] = link_fx_fir(x, state, taps, cfg, name)
% Streaming fixed-point direct-form FIR filter carrying delay-line state across frames.
% Bit-exact with sample-by-sample hardware execution and fx_strict(true).
fi = fixed_fmt(cfg, [name '.input'],   cfg.fx.signal);
fh = fixed_fmt(cfg, [name '.coef'],    cfg.fx.coef);
fp = fixed_fmt(cfg, [name '.product'], cfg.fx.signal);
fa = fixed_fmt(cfg, [name '.acc'],     cfg.fx.acc);
fo = fixed_fmt(cfg, [name '.out'],     cfg.fx.signal);

x = x(:);
N = numel(x);
h = fx_node(taps(:), fh, [name '.coef']);
L = numel(h.q);

xFx = fx_node(x, fi, [name '.input']);
if isempty(state)
    if isreal(xFx.q)
        state = fx_value(zeros(L - 1, 1), fi, 0);
    else
        state = fx_value(complex(zeros(L - 1, 1)), fi, 0);
    end
elseif ~isa(state, 'fx_value')
    state = fx_node(state(:), fi, [name '.input']);
end

% Concatenate delay-line history and current frame input.
xExtQ = [state.q; xFx.q];
xExt = fx_value(xExtQ, fi, max(state.bound, xFx.bound));

% Optional full-precision exact fast path (proven overflow-free, no intermediate rounding).
if isfield(cfg.fx, 'exactFIR') && cfg.fx.exactFIR && ~fx_strict() && ~fx_trace('enabled') ...
        && fp.F == fi.F + fh.F && fa.F == fp.F && isreal(h)
    bound = xExt.bound * sum(abs(h.q));
    productBound = xExt.bound * max(abs(h.q));
    if productBound < 2^(fp.W - double(fp.signed)) && bound < min([2^(fa.W - double(fa.signed)), 2^53]) ...
            && (fp.signed || (all(real(xExt.q) >= 0) && all(imag(xExt.q) >= 0) && all(h.q >= 0))) ...
            && (fa.signed || (all(real(xExt.q) >= 0) && all(imag(xExt.q) >= 0) && all(h.q >= 0)))
        qRe = filter(h.q, 1, real(xExt.q));
        qRe = qRe(L : L + N - 1);
        if ~isreal(xExt.q)
            qIm = filter(h.q, 1, imag(xExt.q));
            qIm = qIm(L : L + N - 1);
            q = complex(qRe, qIm);
        else
            q = qRe;
        end
        yFx = fx_quant(fx_value(q, fa), fo, [name '.out']);
        y = double(yFx);
        state = fx_value(xExtQ(end - (L - 1) + 1 : end), fi, max(state.bound, xFx.bound));
        return
    end
end

% General integer tap-by-tap accumulation (exact match with fx_strict).
if isreal(xExt.q)
    acc = fx_value(zeros(N, 1), fa, 0);
else
    acc = fx_value(complex(zeros(N, 1)), fa, 0);
end
for k = 1:L
    idx = (L - k + 1) : (L - k + N);
    xk = fx_value(xExtQ(idx), fi, xExt.bound);
    hk = fx_value(h.q(k), fh, abs(h.q(k)));
    p = fx_mul(xk, hk, fp, [name '.product']);
    acc = fx_add(acc, p, fa, [name '.acc']);
end
yFx = fx_quant(acc, fo, [name '.out']);
y = double(yFx);
state = fx_value(xExtQ(end - (L - 1) + 1 : end), fi, max(state.bound, xFx.bound));
end
