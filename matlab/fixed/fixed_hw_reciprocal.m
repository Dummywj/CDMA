function [invDen, denInt] = fixed_hw_reciprocal(h)
%FIXED_HW_RECIPROCAL Exact unsigned division with half-up rounding.
% For two complex taps, the sum of four squared W-bit signed components
% fits in 2*W+1 unsigned bits. The quotient is a positive s(24,14) value.
fmt = fx_fmt(24,14);
width = h.fmt.W;
exponent = fmt.F + 2*h.fmt.F;
assert(2*width+1 <= 63 && exponent <= 63, ...
    'fixed_hw_reciprocal:width','Channel energy or numerator exceeds the integer backend.');
re = int64(real(h.q));
im = int64(imag(h.q));
denInt = sum(uint64(re.*re) + uint64(im.*im),'native');
maxQ = bitshift(uint64(1),fmt.W-1)-1;
if denInt == 0
    q = maxQ;
else
    numerator = bitshift(uint64(1),exponent);
    q = idivide(numerator,denInt,'floor');
    remainder = rem(numerator,denInt);
    q = q + uint64(remainder >= denInt-remainder);
end
fx_log('record','rake.invEnergy',denInt==0 || q>maxQ);
invDen = fx_value(double(min(q,maxQ)),fmt);
fx_trace('record','rake.invEnergy',double(invDen));
end
