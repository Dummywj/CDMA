function y = fx_abs2(x, fmt, name)
%FX_ABS2 Exact squared magnitude followed by one real output quantizer.
if nargin < 3
    name = 'abs2';
end
if isa(x,'fx_value')
 y=fx_integer('abs2',x, [],fmt,name);return
end
re2 = fx_exact(real(x), real(x), 'mul', name);
im2 = fx_exact(imag(x), imag(x), 'mul', name);
y = fx_quant(fx_exact(re2, im2, 'add', name), fmt, name);
end
