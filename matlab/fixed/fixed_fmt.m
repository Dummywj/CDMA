function fmt=fixed_fmt(cfg,name,fallback)
% Named overrides use valid MATLAB identifiers, e.g. tx_fir_product.
key=matlab.lang.makeValidName(name);
if isfield(cfg.fx,'nodes') && isfield(cfg.fx.nodes,key)
 fmt=cfg.fx.nodes.(key);
else
 fmt=fallback;
end
end
