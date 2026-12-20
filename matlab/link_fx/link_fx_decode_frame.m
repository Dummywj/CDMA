function [decoded, softCombined, vitInfo] = link_fx_decode_frame(soft, nTotal, nPayload, cfg)
% Deinterleave, repetition soft-combine (R=1/2/4), and Viterbi-decode one frame.
% Explicit nTotal and nPayload parameters support sync-channel time-sharing (Req 5d).
% Uses fixed repetition accumulation when cfg.fixed.Rake=true and own fixed terminated
% Viterbi (vit_decode.m) when cfg.fixed.Viterbi=true.
restored = zeros(size(soft));
restored(cfg.trafficPermutation) = soft;

R = cfg.rateRepetition;
if R > 1
    mat = reshape(restored, R, []);
    if cfg.fixed.Rake
        fIn  = fixed_fmt(cfg, 'rake.soft',   cfg.fx.soft);
        fAcc = fixed_fmt(cfg, 'rake.repAcc', cfg.fx.acc);
        mFx = fx_node(mat, fIn, 'rake.soft');
        sFx = fx_acc(mFx, fAcc, 'rake.repAcc', 1, 'fast');
        if cfg.receiver.lowRateFiveEighths
            f = fx_fmt(8, 9, 'round', 'floor');
            s = fx_quant(sFx, f, 'lr.integer');
            u = fx_shift(s, -2, f, 'lr.fraction');
            t = fx_add(s, u, f, 'lr.sum');
            sOut = fx_shift(t, -1, fIn, 'rake.soft');
        else
            sOut = fx_quant(sFx, fIn, 'rake.soft');
        end
        softCombined = double(sOut).';
    else
        softCombined = sum(mat, 1).';
    end
else
    if cfg.fixed.Rake
        fIn = fixed_fmt(cfg, 'rake.soft', cfg.fx.soft);
        softCombined = double(fx_node(restored, fIn, 'rake.soft'));
    else
        softCombined = restored;
    end
end

assert(numel(softCombined) == 2 * nTotal, ...
    'Expected %d soft symbols for nTotal=%d, got %d.', 2 * nTotal, nTotal, numel(softCombined));

vitInfo = struct();
if cfg.fixed.Viterbi
    depth = cfg.vit.depth;
    if cfg.receiver.lowRateDepth && cfg.tailBits && ...
            ((nTotal == 96 && nPayload == 88) || (nTotal == 48 && nPayload == 40))
        depth = cfg.receiver.lowRateDepth;
    end
    if isempty(depth)
        if cfg.tailBits
            depth = nTotal;
        else
            depth = 40;
        end
    else
        depth = min(depth, nTotal);
    end
    vCfg = struct( ...
        'mode',          'fixed', ...
        'q',             cfg.vit.q, ...
        'scale',         cfg.vit.scale, ...
        'shift',         cfg.vit.shift, ...
        'input',         'soft', ...
        'normalization', cfg.vit.normalization, ...
        'metricWidth',   cfg.vit.metricWidth, ...
        'branchWidth',   cfg.vit.branchWidth, ...
        'depth',         depth, ...
        'terminated',    cfg.tailBits);
    [decFull, vitInfo] = vit_decode(softCombined, vCfg);
    decoded = decFull(1:nPayload);
else
    if cfg.tailBits
        depth = nTotal;
        if ~isempty(cfg.vit.depth), depth = min(cfg.vit.depth, nTotal); end
        decFull = vitdec(softCombined, cfg.trellis, depth, 'term', 'unquant');
        decoded = decFull(1:nPayload);
    else
        decoded = vitdec(softCombined, cfg.trellis, 40, 'trunc', 'unquant');
    end
end
end
