function y=fixed_fir(x,cfg,name)
% Vectorize across samples, with a quantized register after every tap.
x=fx_quant(x,fixed_fmt(cfg,[name '.input'],cfg.fx.signal),[name '.input']);
h=fx_quant(cfg.matchFilterTaps(:),fixed_fmt(cfg,[name '.coef'],cfg.fx.coef),[name '.coef']);
y=zeros(size(x));
for k=1:numel(h)
 p=fx_mul(x(1:end-k+1),h(k),fixed_fmt(cfg,[name '.product'],cfg.fx.signal),[name '.product']);
 y(k:end)=fx_add(y(k:end),p,fixed_fmt(cfg,[name '.acc'],cfg.fx.acc),[name '.acc']);
end
y=fx_quant(y,fixed_fmt(cfg,[name '.out'],cfg.fx.signal),[name '.out']);
end
