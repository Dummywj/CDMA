function y=fixed_fir(x,cfg,name)
% Integer tap products and register updates preserve each quantization point.
fi=fixed_fmt(cfg,[name '.input'],cfg.fx.signal);
fh=fixed_fmt(cfg,[name '.coef'],cfg.fx.coef);
fp=fixed_fmt(cfg,[name '.product'],cfg.fx.signal);
fa=fixed_fmt(cfg,[name '.acc'],cfg.fx.acc);
fo=fixed_fmt(cfg,[name '.out'],cfg.fx.signal);
x=fx_node(x,fi,[name '.input']);
h=fx_node(cfg.matchFilterTaps(:),fh,[name '.coef']);
% An optional full-product architecture has no intermediate rounding. The
% absolute-sum bound covers every prefix and every transposed-FIR state.
if isfield(cfg.fx,'exactFIR') && cfg.fx.exactFIR && ~fx_strict() && ~fx_trace('enabled') ...
 && fp.F==fi.F+fh.F && fa.F==fp.F && isreal(h)
 bound=x.bound*sum(abs(h.q));productBound=x.bound*max(abs(h.q));
 if productBound<2^(fp.W-double(fp.signed)) && bound<min([2^(fa.W-double(fa.signed)) 2^53]) ...
   && (fp.signed || all(real(x.q)>=0) && all(imag(x.q)>=0) && all(h.q>=0)) ...
   && (fa.signed || all(real(x.q)>=0) && all(imag(x.q)>=0) && all(h.q>=0))
  q=filter(h.q,1,real(x.q));
  if ~isreal(x),q=complex(q,filter(h.q,1,imag(x.q)));end
  count=numel(h)*(numel(x)+1)-numel(h)*(numel(h)+1)/2;
  parts={''};if ~isreal(x),parts={'.re','.im'};end
  for k=1:numel(parts),fx_log('zero',[name '.product' parts{k}],count);end
  for k=1:numel(parts),fx_log('zero',[name '.acc' parts{k}],count);end
  y=double(fx_quant(fx_value(q,fa),fo,[name '.out']));return
 end
end
q=zeros(size(x.q));
for k=1:numel(h)
 p=fx_mul(x(1:end-k+1),h(k),fp,[name '.product']);
 z=fx_add(fx_value(q(k:end),fa),p,fa,[name '.acc']);
 q(k:end)=z.q;
end
y=double(fx_quant(fx_value(q,fa),fo,[name '.out']));
end
