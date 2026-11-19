function quantization_validation_worker(out,worker)
% Batching independent frames changes no trellis state or arithmetic order.
addpath('matlab/syncrake');
p=load(fullfile(out,'study.mat'));
pool=load(fullfile(out,'dispatch.mat'));
for id=worker:pool.n:numel(p.tasks)
 t=p.tasks{id};
 file=fullfile(out,sprintf('task_%04d.mat',id));
 csvFile=strrep(file,'.mat','.csv');
 if isfile(file)
  if ~isfile(csvFile)
   saved=load(file,'result'); write_csv(saved.result,csvFile);
  end
  continue
 end
 reuseFloat=isfield(t,'floatErrors');
 assignin('base','cfg',struct());
 c=init_syncrake(struct('shaping',true,'streaming',false,'searcherMode','hw', ...
  'pathDelays',[2;t.delay],'EbNoDb',t.snr,'noiseEnabled',isfinite(t.snr), ...
  'noiseSeedOffset',round(1+(t.snr+4)*4)*100000));
 o=t.overrides;
 f=c;
 names=fieldnames(o);
 for k=1:numel(names),f.(names{k})=o.(names{k});end
 f=fixed_config(f);
 n=t.last-t.first+1;
 fixedSoft=zeros(384,4*n);
 bits=zeros(192,4*n);
 if ~reuseFloat,floatSoft=zeros(384,4*n);end
 rows=zeros(n,12);
 if reuseFloat
  rows(:,[4 11])=[t.floatErrors t.floatLocked];
  rows(:,[6 7 10])=nan;
 end
 logs=cell(n,1);
 tic;
 for b=t.first:t.last
  i=b-t.first+1;
  cols=(i-1)*4+(1:4);
  if ~reuseFloat || b==0
   a=fixed_batch(c,b,false);
   as=reshape(syncrake_step('Deinterleave',a.soft),384,4);
   if reuseFloat
    % Recompute the first float batch at each point with the current model.
    ad=syncrake_step('Viterbi',as);
    assert(nnz(a.bits~=ad)==t.floatErrors(i) && a.decision(1)==t.floatLocked(i), ...
     'Float archive differs at delay %g, Eb/N0 %g',t.delay,t.snr);
   else
    floatSoft(:,cols)=as;
    if i==1
     reference=syncrake_step('Viterbi',as);
     assert(isequal(reference,reshape(vit_decode(as),[],1)),'Float decoder batch reference differs');
    end
   end
  end
  fx_log_reset;
  z=fixed_batch(f,b,false);
  logs{i}=fx_report;
  fixedSoft(:,cols)=reshape(syncrake_step('Deinterleave',z.soft),384,4);
  bits(:,cols)=reshape(z.bits,192,4);
  if ~reuseFloat || b==0
   assert(isequal(z.bits,a.bits),'Paired payloads differ');
  end
  allowed=startsWith(logs{i}.Node,'adc.code') | startsWith(logs{i}.Node,'soft.out');
  rows(i,[1:3 8:9 12])=[t.delay t.snr b sum(logs{i}.Count(allowed)) ...
   sum(logs{i}.Count(~allowed)) z.decision(1)];
  if ~reuseFloat
   soft=z.soft/max(sum(abs(z.h).^2),eps);
   rows(i,[7 10 11])=[nnz(a.decision([1:3 6])~=z.decision([1:3 6])) ...
    sum((soft-a.soft).^2) a.decision(1)];
  end
  if i==1,reference=syncrake_step('Viterbi',fixedSoft(:,cols));end
 end
 if ~reuseFloat,af=vit_decode(floatSoft);end
 fx_log_reset;
 [zf,vitinfo]=vit_decode(fixedSoft,f.viterbi);
 vitlog=fx_report;
 assert(isequal(reference,reshape(zf(:,1:4),[],1)),'Fixed decoder batching differs');
 assert(all(vitlog.Count(~startsWith(vitlog.Node,'vit.soft'))==0),'Viterbi internal overflow');
 for i=1:n
  cols=(i-1)*4+(1:4);
  rows(i,5)=nnz(zf(:,cols)~=bits(:,cols));
  if ~reuseFloat
   rows(i,[4 6])=[nnz(af(:,cols)~=bits(:,cols)) nnz(af(:,cols)~=zf(:,cols))];
  end
 end
 result=array2table(rows,'VariableNames',{'Delay','EbNo','Batch','FloatErrors','FixedErrors', ...
  'DecodedDifferences','DecisionDifferences','Clips','ArithmeticOverflows','SoftError','FloatLocked','FixedLocked'});
 seconds=toc;
 save([file '.tmp'],'t','result','logs','vitlog','vitinfo','seconds');
 movefile([file '.tmp'],file,'f');
 write_csv(result,csvFile);
 fprintf('shard=%d d=%g snr=%g batches=%d:%d errors=%d/%d flips=%g ovf=%d %.2fs\n', ...
  id,t.delay,t.snr,t.first,t.last,sum(rows(:,5)),sum(rows(:,4)),sum(rows(:,7)),sum(rows(:,9)),seconds);
end
end

function write_csv(result,file)
tmp=[file '.tmp'];
writetable(result,tmp,'FileType','text','Delimiter',',');
movefile(tmp,file,'f');
end
