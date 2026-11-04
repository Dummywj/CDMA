function y = fx_shift(x, bits, fmt, name)
%FX_SHIFT Positive bits shift left; negative bits shift right with fmt rounding.
if nargin < 4
    name = 'shift';
end
validateattributes(bits, {'double'}, {'real','scalar','integer','>=',-52,'<=',52});
y = fx_mul(x, pow2(bits), fmt, name);
end
