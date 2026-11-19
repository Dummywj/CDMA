function verify_quantization()
% Full-product FIR must match tap-order arithmetic and complete overflow logs.
addpath('matlab/syncrake');assignin('base','cfg',struct());
c=init_syncrake(struct('shaping',true,'streaming',false,'searcherMode','hw','EbNoDb',-4));a=fixed_batch(c,0);
for f=[2 4 6]
 for stage={'tx','mf'}
  o=fixed_quant_config(stage{1},f);d=c;d.fixed=o.fixed;d.fx=o.fx;d=fixed_config(d);
  if strcmp(stage{1},'tx')
   name='tx.fir';x=zeros(c.txSamples,1);x(1:4:c.chipsPerBatch*4)=a.txChips;
  else
   name='mf';x=a.channel;
  end
  d.fx.exactFIR=false;fx_log_reset;tic;y=fixed_fir(x,d,name);old=toc;log1=fx_report;
  d.fx.exactFIR=true;fx_log_reset;tic;z=fixed_fir(x,d,name);fast=toc;log2=fx_report;
  assert(isequaln(y,z) && isequaln(log1,log2));
  fprintf('EXACT FIR %s f=%d samples=%d values/logs identical %.3fs -> %.3fs PASS\n',name,f,numel(x),old,fast);
 end
end
% Unsupported product rounding must fall back to the original tap path.
d.fx.nodes.mf_product=fx_fmt(16,4);d.fx.exactFIR=false;fx_log_reset;y=fixed_fir(x,d,'mf');r=fx_report;
d.fx.exactFIR=true;fx_log_reset;z=fixed_fir(x,d,'mf');assert(isequaln(y,z) && isequaln(r,fx_report));
assert(isequal(vit_decode(reshape(syncrake_step('Deinterleave',a.soft),384,4)),reshape(a.decoded,192,4)));
fprintf('Quantization FIR fallback and float Viterbi production reference PASS\n');
for overflow={'sat','wrap'}
 for clipped=[false true]
  values=repmat([20;-20],100,3);if clipped,values(1:3,:)=20;end
  fmt=fx_fmt(6,0,'overflow',overflow{1});input=fx_value(values,fx_fmt(8,0));
  fx_log_reset;y=fx_acc(input,fmt,'prefix',1,'sequential');r=fx_report;
  fx_log_reset;z=fx_acc(input,fmt,'prefix',1,'fast');
  assert(isequaln(double(y),double(z)) && isequaln(r,fx_report));
 end
end
fprintf('Actual-prefix proof and true-overflow fallback, sat/wrap values/logs PASS\n');
end
