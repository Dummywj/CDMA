function y = fx_mul(a, b, fmt, name)
%FX_MUL Elementwise multiplication with full precision before output quantization.
if nargin < 4
    name = 'mul';
end
if ~isreal(a) || ~isreal(b)
    y = fx_cmul(a, b, fmt, name);
else
    y = fx_quant(fx_exact(a, b, 'mul', name), fmt, name);
end
end
