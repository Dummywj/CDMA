function [y, state] = race_fast_fir(x, state, taps, cfg, name)
% Use guarded exact integer FIR kernels and preserve the N3 fallback.
formats = {fixed_fmt(cfg, [name '.input'], cfg.fx.signal), ...
    fixed_fmt(cfg, [name '.coef'], cfg.fx.coef), ...
    fixed_fmt(cfg, [name '.product'], cfg.fx.signal), ...
    fixed_fmt(cfg, [name '.acc'], cfg.fx.acc), ...
    fixed_fmt(cfg, [name '.out'], cfg.fx.signal)};
tx = strcmp(name, 'txfir');
if ((tx && formats{3}.F == formats{1}.F + formats{2}.F && formats{3}.F == formats{4}.F) ...
        || (~tx && formats{1}.W <= 11 && formats{3}.F <= formats{4}.F)) ...
        && ~isreal(x) && ~isa(state, 'fx_value')
    [candidate, next, handled] = race_fir_mex(x, n3_format_matrix(formats), taps, state, tx);
    if handled
        y = candidate;
        state = next;
        return;
    end
    if tx && ~isempty(state)
        state = fx_value(state, formats{1});
    end
end
[y, state] = n3_fast_fir(x, state, taps, cfg, name);
end
