function y = fixed_hw_fir(x, cfg, name)
%FIXED_HW_FIR Constant-coefficient FIR with one output quantizer.
% Input and coefficient payloads are integers.  Products and the complete
% accumulator remain at F=input.F+coef.F until the final output boundary.
assert(isfield(cfg,'hw') && cfg.hw.fullPrecisionFIR, ...
    'Hardware FIR requires cfg.hw.fullPrecisionFIR=true');
if strcmp(name,'tx.fir')
    h = cfg.hw.txFirCoefficients;
    inFmt = cfg.hw.groups.txSum;
    outFmt = cfg.hw.groups.txFirOut;
    coeffName = 'tx.fir.coef';
else
    h = cfg.hw.mfCoefficients;
    inFmt = cfg.hw.groups.adcCode;
    outFmt = cfg.hw.groups.mfOut;
    coeffName = 'mf.coef';
end
xv = fx_node(x,inFmt,[name '.input']);
hv = h;
assert(isreal(hv) && isvector(hv));
q = double(xv.q);
c = double(hv.q(:));
% q and c are exact integers.  This convolution is the hardware full-width
% sum, with no per-tap rounding or saturation.
acc = filter(c,1,q);
accFmt = fx_fmt(inFmt.W+hv.fmt.W, inFmt.F+hv.fmt.F);
if ~isreal(q)
    acc = complex(filter(c,1,real(q)),filter(c,1,imag(q)));
end
if any(abs(acc(:)) >= 2^52)
    error('fixed_hw_fir:exactness','FIR accumulator exceeds exact integer range');
end
fx_log('zero',[name '.product'],numel(q)*numel(c));
fx_log('zero',[name '.acc'],numel(acc));
y = double(fx_quant(fx_value(acc,accFmt),outFmt,[name '.out']));
% Keep the interface width explicit for reports and golden-vector checks.
if nargin > 2 && isempty(coeffName), error('fixed_hw_fir:internal',''); end
end
