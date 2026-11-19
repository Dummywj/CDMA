function quantization_soft_worker(out,worker)
% Reuse float observations; decoder columns remain independent 192-bit frames.
addpath('matlab/syncrake');p=load(fullfile(out,'study.mat'));pool=load(fullfile(out,'dispatch.mat'));
for id=worker:pool.n:numel(p.tasks)
 t=p.tasks{id};file=fullfile(out,sprintf('task_%03d.mat',id));if isfile(file),continue;end
 assignin('base','cfg',struct());c=init_syncrake(struct('shaping',true,'streaming',false,'searcherMode','hw', ...
  'pathDelays',[2;t.delay],'EbNoDb',t.snr,'noiseSeedOffset',round((t.snr+4)*4)*100000));rows=[];
 for first=0:20:t.batches-1
  last=min(first+19,t.batches-1);n=last-first+1;s=zeros(384,4*n);bits=zeros(192,4*n);noise=zeros(n,1);
  for b=first:last
   i=b-first+1;cols=(i-1)*4+(1:4);a=fixed_batch(c,b,false);
   s(:,cols)=reshape(syncrake_step('Deinterleave',a.soft),384,4);bits(:,cols)=reshape(a.bits,192,4);
   expected=1-2*reshape(syncrake_step('ConvEncode',a.bits),384,4);
   v=s(:,cols)-expected;noise(i)=sum(v(:).^2);
  end
  baseline=vit_decode(s);
  for candidate=1:size(t.candidates,1)
   v=t.candidates(candidate,:);q=v(1);scale=v(2);F=v(3);fx_log_reset;
   pre=fx_quant(s,fx_fmt(F+6,F),'soft.out');
   d=vit_decode(pre,struct('mode','fixed','q',q,'scale',scale,'metricWidth',q+5,'branchWidth',q+1));
   log=fx_report;assert(all(log.Count(~startsWith(log.Node,'vit.soft'))==0));
   codes=floor((2^q-1)/2-scale*pre+.5);
   for b=first:last
    i=b-first+1;cols=(i-1)*4+(1:4);e=pre(:,cols)-s(:,cols);clipped=codes(:,cols)<0 | codes(:,cols)>2^q-1;
    rows(end+1,:)=[t.delay t.snr b q scale F nnz(bits(:,cols)~=baseline(:,cols)) ...
     nnz(bits(:,cols)~=d(:,cols)) nnz(d(:,cols)~=baseline(:,cols)) nnz(clipped) noise(i) sum(e(:).^2)]; %#ok<AGROW>
   end
  end
  fprintf('soft-range d=%g snr=%g batches=%d:%d six variants PASS\n',t.delay,t.snr,first,last);
 end
 result=array2table(rows,'VariableNames',{'Delay','EbNo','Batch','Q','Scale','SoftF','FloatErrors','FixedErrors','DecodedDifferences','Clips','ReferenceDisturbance','QuantError'});
 save([file '.tmp'],'t','result');movefile([file '.tmp'],file,'f');writetable(result,strrep(file,'.mat','.csv'));
end
end
