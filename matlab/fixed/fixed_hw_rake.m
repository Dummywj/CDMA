function [soft,debug] = fixed_hw_rake(mf, meta, h, cfg)
%FIXED_HW_RAKE Despread, Walsh despread, and two-path MRC without division.
g = cfg.hw.groups;
osr = cfg.samplesPerChip;
tau = round(real(meta(2:3)));
pn = fx_node(conj(cfg.pn),fx_fmt(11,10),'rake.pn');
hfx = fx_node(h,g.pilotH,'rake.h');
z = zeros(1536,2);
for k = 1:2
    trafficStart = cfg.streamingPrefixChips*osr + tau(k);
    seg = mf(trafficStart+(1:osr:cfg.chipsPerBatch*osr));
    seg = fx_node(seg,g.mfOut,['rake.input' num2str(k)]);
    p = fx_cmul(seg,pn,g.mfOut,['rake.despread' num2str(k)]);
    w = fx_mul(reshape(p,64,[]),cfg.trafficWalsh, ...
        fx_fmt(g.mfOut.W,g.mfOut.F),'rake.walsh');
    a = fx_acc(w,fx_fmt(g.mfOut.W+6,g.mfOut.F),'rake.acc',1,'fast');
    a = fx_shift(a,-6,fx_fmt(g.rakeCombine.W,g.rakeCombine.F),'rake.average');
    z(:,k) = double(a).';
end
zfx = fx_node(z,g.rakeCombine,'rake.symbol');
productFmt = g.rakeCombine;
sumFmt = g.rakeCombine;
if cfg.hw.rakeFullPrecision
    % Keep the two weighted products on their joint grid until after gain correction.
    w = cfg.hw.internalWidths;
    productFmt = fx_fmt(w.rakeProduct.W,w.rakeProduct.F);
    sumFmt = fx_fmt(w.rakeProductSum.W,w.rakeProductSum.F);
end
weighted = fx_cmul(zfx,conj(hfx.'),productFmt,'rake.weighted');
combined = fx_acc(weighted,sumFmt,'rake.combine',2,'fast');
% The reciprocal is calculated once per batch from the quantized pilot.
[invDen,denInt] = fixed_hw_reciprocal(hfx);
normalised = fx_mul(real(combined),invDen,g.rakeCombine,'rake.normalise');
soft = double(fx_node(normalised,g.soft,'soft.out'));
if nargout > 1
    debug = struct('z',z,'combined',double(combined),'denInt',denInt, ...
        'den',double(denInt)*2^(-2*g.pilotH.F),'invQ',invDen.q, ...
        'normalised',double(normalised));
end
end
