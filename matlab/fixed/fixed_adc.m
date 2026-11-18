function [y,e,code]=fixed_adc(x,cfg)
% Quantized block power detector followed by a power-of-two analog gain.
w=fx_node(x(1:min(4096,numel(x))),fx_fmt(28,12),'agc.detector');
p=fx_abs2(w,fx_fmt(50,24),'agc.square');
s=fx_acc(p,fx_fmt(52,24),'agc.acc',1,'fast');
% Comparator thresholds select the nearest binary exponent to unit RMS.
s=double(s);e=0; n=numel(w);
while e>-16 && s>n*2^(-2*e+1),e=e-1;end
while e<16 && s<n*2^(-2*e-1),e=e+1;end
a=fx_node(pow2(real(x),e)+1j*pow2(imag(x),e),fixed_fmt(cfg,'adc.code',cfg.fx.signal),'adc.code');
y=fx_shift(a,-e,fixed_fmt(cfg,'adc.physical',cfg.fx.signal),'adc.physical');
y=double(y);
if nargout>2,code=double(a);end
end
