function fixed_sweep_worker(out,worker)
% Each worker owns disjoint shard files; only rename publishes completion.
addpath(fullfile(fileparts(mfilename('fullpath')),'..','syncrake'));
a=load(fullfile(out,'manifest.mat'));m=a.manifest;
d=load(fullfile(out,'dispatch.mat'));shards=d.shards;
for id=worker:d.n:size(shards,1)
 file=fullfile(out,sprintf('shard_%06d.mat',id));
 if isfile(file)
  saved=load(file,'range','records');
  assert(isequal(saved.range,shards(id,:)) && numel(saved.records)==diff(shards(id,2:3))+1,'Invalid completed shard');
  fprintf('SKIP shard %d\n',id);continue
 end
 range=shards(id,:);cfg=m.points{range(1)}.cfg;records=cell(1,range(3)-range(2)+1);seconds=zeros(numel(records),2);
 for b=range(2):range(3)
  i=b-range(2)+1;fx_log_reset;tic;z=fixed_batch(cfg,b);seconds(i,2)=toc;overflow=fx_report;
  r=struct('point',range(1),'batch',b,'bitErrors',nnz(z.bits~=z.decoded), ...
   'bits',numel(z.bits),'decoded',z.decoded,'decision',z.decision,'overflow',overflow,'errors',struct(), ...
   'bitDifferences',0,'decisionDifferences',0);
  if strcmp(m.job.mode,'identity')
   c=cfg;names=fieldnames(c.fixed);for k=1:numel(names),c.fixed.(names{k})=false;end
   if isfield(c,'viterbi'),c.viterbi.mode='float';end
   tic;a=fixed_batch(c,b);seconds(i,1)=toc;
   r.bitDifferences=nnz(a.decoded~=z.decoded);
   r.decisionDifferences=nnz(a.decision([1:3 6])~=z.decision([1:3 6]));
   assert(r.bitDifferences==0 && r.decisionDifferences==0 && all(overflow.Count==0),'Identity failed');
   if ~cfg.noiseEnabled,assert(isequal(z.bits,z.decoded));end
   z.soft=z.soft/sum(abs(z.h).^2);names=fieldnames(a);
   for k=1:numel(names)
    key=names{k};v=a.(key);e=z.(key)-v;
    r.errors.(key)=[max(abs(e(:))) sum(abs(v(:)).^2) sum(abs(e(:)).^2)];
   end
  end
  records{i}=r;fprintf('point=%d batch=%d PASS %.3fs\n',range(1),b,seconds(i,2));
 end
 tmp=[file '.tmp'];save(tmp,'range','records','seconds','-v7');movefile(tmp,file,'f');
end
end
