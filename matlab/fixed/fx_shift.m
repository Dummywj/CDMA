function y = fx_shift(x, bits, fmt, name)
%FX_SHIFT Positive bits shift left; negative bits shift right with fmt rounding.
if nargin < 4
    name = 'shift';
end
validateattributes(bits, {'double'}, {'real','scalar','integer','>=',-52,'<=',52});
if isa(x,'fx_value')
 if fx_strict()
  fx_debug('record',name,'strict');y=fx_pack(fx_shift(double(x),bits,fmt,name),fmt);
 elseif bits<=x.fmt.F && x.fmt.F-bits<=52
  f=x.fmt;f.F=f.F-bits;y=fx_quant(fx_value(x.q,f,x.bound),fmt,name);
 else
  fx_debug('record',name,'dynamic');y=fx_pack(fx_shift(double(x),bits,fmt,name),fmt);
 end
else,y = fx_mul(x, pow2(bits), fmt, name);end
end
