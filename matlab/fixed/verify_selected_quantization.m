function verify_selected_quantization()
% Check the selected preset at range extremes and without channel noise.
addpath('matlab/syncrake');o=fixed_quant_config('selected');rows=[];
for delay=[7 7.5]
 for snr=[Inf -4 0 2 6]
  assignin('base','cfg',struct());c=init_syncrake(struct('shaping',true,'streaming',false,'searcherMode','hw', ...
   'pathDelays',[2;delay],'EbNoDb',snr,'noiseEnabled',isfinite(snr)));
  names=fieldnames(o);f=c;for k=1:numel(names),f.(names{k})=o.(names{k});end
  f=fixed_config(f);
  for b=0:2
   fx_log_reset;z=fixed_batch(f,b);r=fx_report;
   allowed=startsWith(r.Node,'adc.code') | startsWith(r.Node,'vit.soft');
   assert(all(r.Count(~allowed)==0),'Unexpected arithmetic saturation');
   be=nnz(z.bits~=z.decoded);if isinf(snr),assert(be==0,'Noiseless payload failure');end
   rows(end+1,:)=[delay snr b be sum(r.Count(~allowed))]; %#ok<AGROW>
  end
 end
end
writetable(array2table(rows,'VariableNames',{'Delay','EbNo','Batch','Errors','ArithmeticOverflows'}),'results/fixed/quantization/extremes.csv');
fx_log_reset;fast=fixed_batch(f,0);fastlog=fx_report;
old=fx_strict(true);cleanup=onCleanup(@()fx_strict(old));
fx_log_reset;strict=fixed_batch(f,0);strictlog=fx_report;clear cleanup
assert(isequaln(fast,strict) && isequaln(fastlog,strictlog),'Selected strict production comparison differs');
fprintf('Selected complete batch and overflow logs, fast vs strict bit-exact PASS\n');
% Dense frequency-response checks use the same 590/740 kHz mask as stage 3.
assignin('base','cfg',c);h=c.matchFilterTaps(:);freq=(0:65536)'*c.chipRate*4/131072;
rows=[];
for bits=6:16
 q=floor(h*2^bits+.5)/2^bits;response=abs(fft(q,131072));response=response(1:65537);
 db=20*log10(max(response,realmin)/sum(h));pb=db(freq<=590e3);mid=(max(pb)+min(pb))/2;
 ripple=(max(pb)-min(pb))/2;stop=max(db(freq>=740e3))-mid;
 rows(end+1,:)=[bits+1 bits ripple stop ripple<=1.5 && stop<=-40]; %#ok<AGROW>
end
t=array2table(rows,'VariableNames',{'W','F','PassbandHalfRipple_dB','WorstStopband_dB','MaskPass'});
writetable(t,'results/fixed/quantization/fir-coefficient-mask.csv');assert(t.MaskPass(t.F==10));
fprintf('SELECTED preset: 30 extreme/noiseless batches, arithmetic zero overflow; FIR coefficient mask PASS\n');
end
