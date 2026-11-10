function y = fx_cmul(a, b, fmt, name)
%FX_CMUL Four exact products, two exact sums, then one quantizer per part.
if nargin < 4
    name = 'cmul';
end
if isa(a,'fx_value') || isa(b,'fx_value')
 y=fx_integer('cmul',a, b,fmt,name);return
end
% A real operand makes two partial products identically zero. Their guards
% are implied by the remaining products; retain both component log streams.
if isreal(b)
    re = fx_exact(real(a), b, 'mul', name);
    im = fx_exact(imag(a), b, 'mul', name);
    y = complex(fx_quant(re, fmt, [char(name) '.re']), ...
        fx_quant(im, fmt, [char(name) '.im']));
    return;
elseif isreal(a)
    re = fx_exact(a, real(b), 'mul', name);
    im = fx_exact(a, imag(b), 'mul', name);
    y = complex(fx_quant(re, fmt, [char(name) '.re']), ...
        fx_quant(im, fmt, [char(name) '.im']));
    return;
end
ac = fx_exact(real(a), real(b), 'mul', name);
bd = fx_exact(imag(a), imag(b), 'mul', name);
ad = fx_exact(real(a), imag(b), 'mul', name);
bc = fx_exact(imag(a), real(b), 'mul', name);
re = fx_exact(ac, bd, 'sub', name);
im = fx_exact(ad, bc, 'add', name);
y = complex(fx_quant(re, fmt, [char(name) '.re']), ...
    fx_quant(im, fmt, [char(name) '.im']));
end
