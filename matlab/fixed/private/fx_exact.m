function y = fx_exact(a, b, op, name)
% Compute real dyadic operations only after checking integer intermediates.
if fx_strict(),fx_debug('record',name,'strict');else,fx_debug('record',name,'dynamic');end
fx_input(a, name);
fx_input(b, name);
fx_guard(a, name);
fx_guard(b, name);
[na, ea] = dyadic(a);
[nb, eb] = dyadic(b);
expanded = na + nb;
z = zeros(size(expanded));
na = na + z;
nb = nb + z;
ea = ea + z;
eb = eb + z;
if strcmp(op, 'mul')
    n = na .* nb;
    fx_guard(n, name);
    fx_guard(pow2(n, max(ea + eb, 0)), name);
    exponent = ea + eb;
    y = pow2(n, exponent);
else
    % Zero must not force unnecessary exponent alignment.
    ea(na == 0) = 1024;
    eb(nb == 0) = 1024;
    e = min(ea, eb);
    e(e == 1024) = 0;
    ea(na == 0) = e(na == 0);
    eb(nb == 0) = e(nb == 0);
    aa = pow2(na, ea - e);
    bb = pow2(nb, eb - e);
    fx_guard(aa, name);
    fx_guard(bb, name);
    if strcmp(op, 'add')
        n = aa + bb;
    else
        n = aa - bb;
    end
    fx_guard(n, name);
    fx_guard(pow2(n, max(e, 0)), name);
    exponent = e;
    y = pow2(n, exponent);
end
restored = pow2(y, -exponent);
assert(all(isfinite(y(:))) && all(restored(:) == n(:)), ...
    'fx:Exactness', 'Node %s: physical value exceeds double exponent range.', name);
end

function [n, e] = dyadic(x)
% Reduce each binary significand to its odd integer representation.
[f, e] = log2(abs(x));
n = sign(x) .* (f * 2^53);
e = e - 53;
% Isolate the least significant set bit in an unsigned exact significand.
u = uint64(abs(n));
low = bitand(u, bitcmp(u) + uint64(1));
[~, shift] = log2(double(low));
shift = max(0, shift - 1);
n = pow2(n, -shift);
e = e + shift;
end
