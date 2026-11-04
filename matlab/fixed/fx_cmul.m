function y = fx_cmul(a, b, fmt, name)
%FX_CMUL Four exact products, two exact sums, then one quantizer per part.
if nargin < 4
    name = 'cmul';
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
