function quantization_validation_worker(out,worker)
% Batching independent frames changes no trellis state or arithmetic order.
addpath('matlab/syncrake');p=load(fullfile(out,'study.mat'));pool=load(fullfile(out,'dispatch.mat'));
for id=worker:pool.n:numel(p.tasks)
 t=p.tasks{id};file=fullfile(out,sprintf('task_%04d.mat',id));if isfile(file),continue;end
 assignin('base','cfg',struct());c=init_syncrake(struct('shaping',true,'searcherMode','hw', ...
  'pathDelays',[2;t.delay],'EbNoDb',t.snr,'noiseEnabled',isfinite(t.snr), ...
  'noiseSeedOffset',round(1+(t.snr+4)*4)*100000));
 o=t.overrides;f=c;names=fieldnames(o);for k=1:numel(names),f.(names{k})=o.(names{k});end
 f=fixed_config(f);n=t.last-t.first+1;floatSoft=zeros(384,4*n);fixedSoft=floatSoft;bits=zeros(192,4*n);
 rows=zeros(n,12);logs=cell(n,1);tic;
 for b=t.first:t.last
  i=b-t.first+1;cols=(i-1)*4+(1:4);a=fixed_batch(c,b,false);fx_log_reset;z=fixed_batch(f,b,false);logs{i}=fx_report;
  assignin('base','cfg',c);floatSoft(:,cols)=reshape(syncrake_step('Deinterleave',a.soft),384,4);
  fixedSoft(:,cols)=reshape(syncrake_step('Deinterleave',z.soft),384,4);bits(:,cols)=reshape(a.bits,192,4);
  r=logs{i};allowed=startsWith(r.Node,'adc.code') | startsWith(r.Node,'soft.out');
  soft=z.soft/max(sum(abs(z.h).^2),eps);
  rows(i,:)=[t.delay t.snr b 0 0 0 nnz(a.decision([1:3 6])~=z.decision([1:3 6])) ...
   sum(r.Count(allowed)) sum(r.Count(~allowed)) sum((soft-a.soft).^2) a.decision(1) z.decision(1)];
  if b==t.first
   assignin('base','cfg',c);reference=syncrake_step('Viterbi',floatSoft(:,cols));
   assert(isequal(reference,reshape(vit_decode(floatSoft(:,cols)),[],1)),'Float decoder batch reference differs');
   assignin('base','cfg',f);reference=syncrake_step('Viterbi',fixedSoft(:,cols));
  end
 end
 af=vit_decode(floatSoft);fx_log_reset;[zf,vitinfo]=vit_decode(fixedSoft,f.viterbi);vitlog=fx_report;
 assert(isequal(reference,reshape(zf(:,1:4),[],1)),'Fixed decoder batching differs');
 assert(all(vitlog.Count(~startsWith(vitlog.Node,'vit.soft'))==0),'Viterbi internal overflow');
 for i=1:n
  cols=(i-1)*4+(1:4);rows(i,4:6)=[nnz(af(:,cols)~=bits(:,cols)) nnz(zf(:,cols)~=bits(:,cols)) nnz(af(:,cols)~=zf(:,cols))];
 end
 result=array2table(rows,'VariableNames',{'Delay','EbNo','Batch','FloatErrors','FixedErrors','DecodedDifferences','DecisionDifferences','Clips','ArithmeticOverflows','SoftError','FloatLocked','FixedLocked'});
 seconds=toc;save([file '.tmp'],'t','result','logs','vitlog','vitinfo','seconds');movefile([file '.tmp'],file,'f');writetable(result,strrep(file,'.mat','.csv'));
 fprintf('shard=%d d=%g snr=%g batches=%d:%d errors=%d/%d flips=%d ovf=%d %.2fs\n',id,t.delay,t.snr,t.first,t.last,sum(rows(:,5)),sum(rows(:,4)),sum(rows(:,7)),sum(rows(:,9)),seconds);
end
end
