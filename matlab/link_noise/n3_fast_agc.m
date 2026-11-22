function [y, gainSymbols, blockGainsDb, state, probes] = n3_fast_agc(x, state, cfg, frozen)
% Fixed VGA/ADC/detector loop for the N3 width tables.
minimum = round(cfg.agcMinGainDb / cfg.agcStepDb);
maximum = round(cfg.agcMaxGainDb / cfg.agcStepDb);
gainDbs = (minimum:maximum).' * cfg.agcStepDb;
gains = arrayfun(@(db) 10^(db / 20), gainDbs);
formats = {fixed_fmt(cfg, 'adc.out', cfg.fx.signal), ...
    fixed_fmt(cfg, 'agc.detector', cfg.fx.agcDetector), ...
    fixed_fmt(cfg, 'agc.sq', cfg.fx.energy), ...
    fixed_fmt(cfg, 'agc.acc', cfg.fx.energy)};
block = cfg.agcBlockSamples;
loFmt = fixed_fmt(cfg, 'agc.threshLo', cfg.fx.energy);
hiFmt = fixed_fmt(cfg, 'agc.threshHi', cfg.fx.energy);
assert(loFmt.F == formats{4}.F && hiFmt.F == formats{4}.F);
lo = fx_node(block * cfg.agcTargetPower * 10^(-cfg.agcStepDb / 20), loFmt, 'agc.threshLo');
hi = fx_node(block * cfg.agcTargetPower * 10^(cfg.agcStepDb / 20), hiFmt, 'agc.threshHi');
[y, used, last] = n3_frontend_mex('agc', x, n3_format_matrix(formats), gains, ...
    state.gainIdx - minimum, block, lo.q, hi.q, double(frozen));
blockGainsDb = gainDbs(used + 1);
gainSymbols = repelem(gains(used + 1), block / (64 * cfg.samplesPerChip));
state.gainIdx = last + minimum;
state.gainDb = state.gainIdx * cfg.agcStepDb;
probes = struct();
end
