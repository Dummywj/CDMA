function y=fx_integer_acc(x,fmt,name,dim,mode)
% Preserve per-step saturation; use a static absolute prefix bound if possible.
if fx_strict()
 fx_debug('record',name,'strict');y=fx_pack(fx_acc(double(x),fmt,name,dim,mode),fmt);return
end
fx_validate(fmt);
validateattributes(dim,{'double'},{'scalar','integer','positive','finite'});
assert(any(strcmp(mode,{'sequential','fast'})),'fx:Mode','Unknown accumulator mode.');
if ~isreal(x)
 a=fx_integer_acc(real(x),fmt,[char(name) '.re'],dim,mode);
 b=fx_integer_acc(imag(x),fmt,[char(name) '.im'],dim,mode);
 y=fx_value(complex(a.q,b.q),fmt,max(a.bound,b.bound));return
end
order=[dim,1:dim-1,dim+1:max(ndims(x.q),dim)];v=permute(x.q,order);shape=size(v);n=size(v,1);v=reshape(v,n,prod(shape(2:end)));
lo=-double(fmt.signed)*2^(fmt.W-double(fmt.signed));hi=2^(fmt.W-double(fmt.signed))-1;
path='format';bound=uint64(n)*uint64(2^(x.fmt.W-double(x.fmt.signed)));
if bound>=uint64(2^53) || double(bound)*2^(fmt.F-x.fmt.F)>hi || -double(bound)*2^(fmt.F-x.fmt.F)<lo
 path='range';bound=uint64(n)*uint64(x.bound);
end
canFast=fmt.F>=x.fmt.F && bound<uint64(2^53) && double(bound)*2^(fmt.F-x.fmt.F)<=hi && -double(bound)*2^(fmt.F-x.fmt.F)>=lo;
pre=[];
if strcmp(mode,'fast') && ~canFast && fmt.F>=x.fmt.F && bound<uint64(2^53)
 % The absolute bound proves integer cumsum exactness even when it cannot
 % prove register range. Check every actual prefix before bypassing sat/wrap.
 pre=cumsum(v,1);scaled=pre*2^(fmt.F-x.fmt.F);
 canFast=all(scaled(:)>=lo & scaled(:)<=hi);path='prefix';
end
if strcmp(mode,'fast') && canFast
 fx_debug('record',name,path);q=sum(v,1)*2^(fmt.F-x.fmt.F);fx_log('record',name,false(size(v)));
 if fx_trace('enabled') && n>0
  if isempty(pre),pre=cumsum(v,1);end
  fx_trace('record',name,reshape(pre.',[],1)*2^-x.fmt.F);
 end
else
 q=zeros(1,size(v,2));
 for k=1:n
  z=fx_add(fx_value(q,fmt),fx_value(v(k,:),x.fmt,x.bound),fmt,name);q=z.q;
 end
end
shape(1)=1;y=fx_value(ipermute(reshape(q,shape),order),fmt);
end
