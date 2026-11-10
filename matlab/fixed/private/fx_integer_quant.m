function y=fx_integer_quant(q,F,fmt,name)
% Quantize an exactly proven integer intermediate, preserving I/Q log order.
if ~isreal(q)
 a=fx_integer_quant(real(q),F,fmt,[char(name) '.re']);
 b=fx_integer_quant(imag(q),F,fmt,[char(name) '.im']);
 y=fx_value(complex(a.q,b.q),fmt,max(a.bound,b.bound));return
end
scaled=q*2^(fmt.F-F);
v=floor(scaled);r=scaled-v;
if strcmp(fmt.round,'round'),v=v+(r>=.5);
elseif strcmp(fmt.round,'convergent'),v=v+(r>.5 | (r==.5 & mod(v,2)~=0));end
lo=-double(fmt.signed)*2^(fmt.W-double(fmt.signed));hi=2^(fmt.W-double(fmt.signed))-1;
over=v<lo | v>hi;
if strcmp(fmt.overflow,'sat'),v=min(max(v,lo),hi);
else,v=mod(v,2^fmt.W);if fmt.signed,v(v>hi)=v(v>hi)-2^fmt.W;end;end
fx_log('record',name,over);
y=fx_value(v,fmt);
fx_trace('record',name,v*2^-fmt.F);
end
