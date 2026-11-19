function y = fixed_hw_fir(x, cfg, name, zeroStuffing)
%FIXED_HW_FIR Constant-coefficient FIR with one output quantizer.
% Input and coefficient payloads are integers.  Products and the complete
% accumulator remain at F=input.F+coef.F until the final output boundary.
if nargin<4, zeroStuffing=1; end
assert(isfield(cfg,'hw') && cfg.hw.fullPrecisionFIR, ...
    'Hardware FIR requires cfg.hw.fullPrecisionFIR=true');
if strcmp(name,'tx.fir')
    h = cfg.hw.txFirCoefficients;
    inFmt = cfg.hw.groups.txSum;
    outFmt = cfg.hw.groups.txFirOut;
else
    h = cfg.hw.mfCoefficients;
    inFmt = cfg.hw.groups.adcCode;
    outFmt = cfg.hw.groups.mfOut;
end
xv = fx_node(x,inFmt,[name '.input']);
hv = h;
assert(isreal(hv) && isvector(hv));
q = double(xv.q);
c = double(hv.q(:));
% q and c are exact integers.  This convolution is the hardware full-width
% sum, with no per-tap rounding or saturation.
accFmt = fx_fmt(inFmt.W+hv.fmt.W+ceil(log2(numel(c))),inFmt.F+hv.fmt.F);
if zeroStuffing>1
    % Samples in each phase see only one phase of the integer tap vector.
    acc = zeros(size(q),'like',q);
    for phase=1:min(zeroStuffing,numel(q))
        indices=phase:zeroStuffing:numel(q);
        chips=q(1:zeroStuffing:1+(numel(indices)-1)*zeroStuffing);
        phaseTaps=c(phase:zeroStuffing:end);
        if ~isempty(phaseTaps)
            acc(indices)=filter(phaseTaps,1,chips);
        end
    end
else
    acc = filter(c,1,q);
end
if any(abs(acc(:)) >= 2^52)
    error('fixed_hw_fir:exactness','FIR accumulator exceeds exact integer range');
end
fx_log('zero',[name '.product'],numel(q)*numel(c));
fx_log('zero',[name '.acc'],numel(acc));
y = double(fx_quant(fx_value(acc,accFmt),outFmt,[name '.out']));
end
