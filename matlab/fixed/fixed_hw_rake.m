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
weighted = fx_cmul(zfx,conj(hfx.'),g.rakeCombine,'rake.weighted');
combined = fx_acc(weighted,g.rakeCombine,'rake.combine',2,'fast');
% The reciprocal channel-energy is computed once per pilot block.  It is a
% constant multiplier for all traffic samples, so no per-sample divider is
% present in the streaming path.
den = sum(abs(double(hfx)).^2);
invDen = fx_node(1/max(den,eps),fx_fmt(24,14),'rake.invEnergy');
normalised = fx_mul(real(combined),invDen,g.rakeCombine,'rake.normalise');
soft = double(fx_node(normalised,g.soft,'soft.out'));
if nargout > 1
    debug = struct('z',z,'combined',double(combined),'den',den, ...
        'normalised',double(normalised));
end
end
