function y = fx_sub(a, b, fmt, name)
%FX_SUB Exact componentwise operation followed by output quantization.
if nargin < 4
    name = 'sub';
end
if isa(a,'fx_value') || isa(b,'fx_value')
 y=fx_integer('sub',a, b,fmt,name);return
end
re = fx_exact(real(a), real(b), 'sub', name);
if isreal(a) && isreal(b)
    y = fx_quant(re, fmt, name);
else
    im = fx_exact(imag(a), imag(b), 'sub', name);
    y = complex(fx_quant(re, fmt, [char(name) '.re']), ...
        fx_quant(im, fmt, [char(name) '.im']));
end
end
