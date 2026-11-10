function y = fx_add(a, b, fmt, name)
%FX_ADD Exact componentwise operation followed by output quantization.
if nargin < 4
    name = 'add';
end
if isa(a,'fx_value') || isa(b,'fx_value')
 y=fx_integer('add',a, b,fmt,name);return
end
re = fx_exact(real(a), real(b), 'add', name);
if isreal(a) && isreal(b)
    y = fx_quant(re, fmt, name);
else
    im = fx_exact(imag(a), imag(b), 'add', name);
    y = complex(fx_quant(re, fmt, [char(name) '.re']), ...
        fx_quant(im, fmt, [char(name) '.im']));
end
end
