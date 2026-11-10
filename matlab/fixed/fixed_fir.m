function y=fixed_fir(x,cfg,name)
% Integer tap products and register updates preserve each quantization point.
fi=fixed_fmt(cfg,[name '.input'],cfg.fx.signal);
fh=fixed_fmt(cfg,[name '.coef'],cfg.fx.coef);
fp=fixed_fmt(cfg,[name '.product'],cfg.fx.signal);
fa=fixed_fmt(cfg,[name '.acc'],cfg.fx.acc);
fo=fixed_fmt(cfg,[name '.out'],cfg.fx.signal);
x=fx_node(x,fi,[name '.input']);
h=fx_node(cfg.matchFilterTaps(:),fh,[name '.coef']);
q=zeros(size(x.q));
for k=1:numel(h)
 p=fx_mul(x(1:end-k+1),h(k),fp,[name '.product']);
 z=fx_add(fx_value(q(k:end),fa),p,fa,[name '.acc']);
 q(k:end)=z.q;
end
y=double(fx_quant(fx_value(q,fa),fo,[name '.out']));
end
