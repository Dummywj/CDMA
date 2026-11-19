function quantization_worker(out,worker)
% Retain paired per-batch errors and local arithmetic diagnostics.
addpath('matlab/syncrake');p=load(fullfile(out,'study.mat'));pool=load(fullfile(out,'dispatch.mat'));
for id=worker:pool.n:numel(p.tasks)
 t=p.tasks{id};file=fullfile(out,sprintf('task_%03d.mat',id));if isfile(file),continue;end
 rows=[];logs={};
 for b=0:t.batches-1
  assignin('base','cfg',struct());c=init_syncrake(struct('shaping',true,'streaming',false,'searcherMode','hw', ...
   'pathDelays',[2;t.delay],'EbNoDb',t.snr,'noiseEnabled',isfinite(t.snr),'noiseSeedOffset',round((t.snr+4)*4)*100000));
  a=fixed_batch(c,b);a.batch=b;
  expected=syncrake_step('Interleave',syncrake_step('ConvEncode',a.bits));expected=1-2*expected;
  noise=sum((a.soft-expected).^2);be=nnz(a.bits~=a.decoded);
  for f=t.values
   o=fixed_quant_config(t.stage,f);fx_log_reset;tic;z=quantization_apply(a,c,o,t.stage);seconds=toc;
   q=z.soft;if strcmp(t.stage,'rake'),q=q/max(sum(abs(z.h).^2),eps);end
   log=fx_report;clip=sum(log.Count);
   allowed=startsWith(log.Node,'adc.code') | startsWith(log.Node,'vit.soft') | startsWith(log.Node,'soft.out');
   other=sum(log.Count(~allowed));
   e=sum((q-a.soft).^2);m=nnz(a.decision([1:3 6])~=z.decision([1:3 6]));
   rows(end+1,:)=[t.delay t.snr b f be nnz(a.bits~=z.decoded) nnz(a.decoded~=z.decoded) noise e m clip other seconds]; %#ok<AGROW>
   logs{end+1}=log; %#ok<AGROW>
   fprintf('%s d=%g snr=%g b=%d f=%d errors=%d/%d qratio=%.5g flips=%d overflow=%g %.2fs\n',t.stage,t.delay,t.snr,b,f,rows(end,6),be,e/noise,m,other,seconds);
  end
 end
 result=array2table(rows,'VariableNames',{'Delay','EbNo','Batch','Precision','FloatErrors','FixedErrors','DecodedDifferences','ReferenceDisturbance','QuantError','DecisionDifferences','Clips','ArithmeticOverflows','Seconds'});
 save([file '.tmp'],'t','result','logs');movefile([file '.tmp'],file,'f');
 writetable(result,strrep(file,'.mat','.csv'));
end
end
