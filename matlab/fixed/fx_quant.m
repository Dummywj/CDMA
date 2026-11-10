function y = fx_quant(x, fmt, name)
%FX_QUANT Quantize physical double values, logging I/Q independently.
if nargin < 3
    name = 'quant';
end
if isa(x,'fx_value')
 y=fx_integer('quant',x, [],fmt,name);return
end
if fx_strict(),fx_debug('record',name,'strict');else,fx_debug('record',name,'boundary');end
fx_validate(fmt);
fx_input(x, name);
if ~isreal(x)
    y = complex(fx_quant(real(x), fmt, [char(name) '.re']), ...
        fx_quant(imag(x), fmt, [char(name) '.im']));
    return;
end
scaled = pow2(x, fmt.F);
fx_guard(scaled, name);
q = floor(scaled);
fraction = scaled - q;
switch fmt.round
    case 'round'
        % Equivalent to floor(scaled+0.5), without losing large odd integers.
        q = q + (fraction >= 0.5);
    case 'convergent'
        q = q + (fraction > 0.5 | (fraction == 0.5 & mod(q,2) ~= 0));
end
fx_guard(q, name);
lo = -double(fmt.signed) * 2^(fmt.W - double(fmt.signed));
hi = 2^(fmt.W - double(fmt.signed)) - 1;
over = q < lo | q > hi;
if strcmp(fmt.overflow, 'sat')
    q = min(max(q, lo), hi);
else
    % Avoid q-lo: that offset could exceed double's exact integer range.
    q = mod(q, 2^fmt.W);
    if fmt.signed
        q(q > hi) = q(q > hi) - 2^fmt.W;
    end
end
fx_log('record', name, over);
y = pow2(q, -fmt.F);
fx_trace('record',name,y);
end
