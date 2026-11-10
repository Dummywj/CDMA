function y=fx_integer(op,a,b,fmt,name)
% Static declaration proof, then one cached array range bound, then legacy.
fx_validate(fmt);
if fx_strict(),y=slow(op,a,b,fmt,name,'strict');return;end
if ~isa(a,'fx_value'),a=constant(a);end
if ~isa(b,'fx_value') && ~isempty(b),b=constant(b);end
if ~isa(a,'fx_value') || (~isempty(b) && ~isa(b,'fx_value'))
 y=slow(op,a,b,fmt,name,'dynamic');return
end
for pass=1:2
 if pass==1
  A=max(a.bound,2^(a.fmt.W-double(a.fmt.signed)));
  if ~isempty(b),B=max(b.bound,2^(b.fmt.W-double(b.fmt.signed)));end
 else
  A=a.bound;if ~isempty(b),B=b.bound;end
 end
 F=a.fmt.F;
 switch op
  case 'quant',bound=uint64(A);
  case {'mul','cmul'}
   F=F+b.fmt.F;bound=uint64(A)*uint64(B);
   if ~isreal(a) && ~isreal(b),bound=bound*uint64(2);end
  case 'abs2',F=2*F;bound=uint64(A)*uint64(A)*uint64(2);
  otherwise
   F=max(F,b.fmt.F);
   bound=uint64(A)*uint64(2^(F-a.fmt.F))+uint64(B)*uint64(2^(F-b.fmt.F));
 end
 % All intermediates and rounded/scaled integers obey the old strict bound.
 good=bound<uint64(2^53) && double(bound)*2^max(fmt.F-F,0)<2^53-1;
 if good,break;end
end
if ~good,y=slow(op,a,b,fmt,name,'dynamic');return;end
paths={'format','range'};fx_debug('record',name,paths{pass});
switch op
 case 'quant',q=a.q;
 case {'mul','cmul'}
  if isreal(b)
   re=real(a.q).*b.q;im=imag(a.q).*b.q;
  elseif isreal(a)
   re=a.q.*real(b.q);im=a.q.*imag(b.q);
  else
   re=real(a.q).*real(b.q)-imag(a.q).*imag(b.q);
   im=real(a.q).*imag(b.q)+imag(a.q).*real(b.q);
  end
  if isreal(a) && isreal(b),q=re;else,q=complex(re,im);end
 case 'abs2',q=real(a.q).^2+imag(a.q).^2;
 otherwise
  aa=a.q*2^(F-a.fmt.F);bb=b.q*2^(F-b.fmt.F);
  if strcmp(op,'add'),q=aa+bb;else,q=aa-bb;end
end
% cmul always emits both streams, even when the imaginary result is zero.
if strcmp(op,'cmul') || ((strcmp(op,'mul') || strcmp(op,'add') || strcmp(op,'sub')) && (~isreal(a) || ~isreal(b)))
 re=fx_integer_quant(real(q),F,fmt,[char(name) '.re']);
 im=fx_integer_quant(imag(q),F,fmt,[char(name) '.im']);
 y=fx_value(complex(re.q,im.q),fmt,max(re.bound,im.bound));
else,y=fx_integer_quant(q,F,fmt,name);end
end
function x=constant(x)
if isa(x,'double') && all(isfinite(x(:))) && all(real(x(:))==fix(real(x(:)))) && all(imag(x(:))==fix(imag(x(:)))) && all(abs(x(:))<2^53)
 x=fx_value(x,fx_fmt(53,0));
end
end
function y=slow(op,a,b,fmt,name,path)
fx_debug('record',name,path);
if isa(a,'fx_value'),a=double(a);end
if isa(b,'fx_value'),b=double(b);end
if any(strcmp(op,{'quant','abs2'})),v=feval(['fx_' op],a,fmt,name);
else,v=feval(['fx_' op],a,b,fmt,name);end
y=fx_pack(v,fmt);
end
