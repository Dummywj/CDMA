function verify_fixed_parallel(stage)
% End-to-end acceptance; large benchmarks intentionally run one at a time.
if nargin<1,stage='smoke';end
base='results/fixed/parallel';
job=struct('configs',{{struct('pathDelays',[2;7])}},'ebno',[-2 0 2], ...
 'batches',200,'mode','fixed','outputDir','');
if strcmp(stage,'robustness')
 job.batches=4;job.ebno=[0 2];job.outputDir=fullfile(base,'smoke6');
 a=load(fullfile(job.outputDir,'result.mat'));
 job.outputDir=fullfile(base,'failure');if ~isfolder(job.outputDir),mkdir(job.outputDir);end
 bad=fullfile(job.outputDir,'shard_000001.mat');if isfile(bad),delete(bad);end
 if isfile([bad '.tmp']),delete([bad '.tmp']);end
 mkdir([bad '.tmp']);failed=false;
 try
  fixed_sweep(job,'workers',6,'shardSize',2);
 catch
  failed=true;
 end
 assert(failed && ~isfile(bad),'Write failure was not reported');
 rmdir([bad '.tmp']);b=fixed_sweep(job,'workers',6,'shardSize',2);assert(isequaln(a.result,b));
 job.outputDir=fullfile(base,'smoke6');
 file=fullfile(job.outputDir,'shard_000001.mat');
 movefile(file,[file '.tmp'],'f');
 b=fixed_sweep(job,'workers',6,'shardSize',2);assert(isequaln(a.result,b));
 rejected=false;
 try
  fixed_sweep(job,'workers',9);
 catch
  rejected=true;
 end
 assert(rejected,'Worker cap missing');
 job.batches=5;rejected=false;
 try
  fixed_sweep(job,'workers',1,'shardSize',2);
 catch
  rejected=true;
 end
 assert(rejected,'Manifest mismatch accepted');
 % Compare a batch directly with the original serial production entry.
 addpath('matlab/syncrake');assignin('base','cfg',struct());
 c=init_syncrake(struct('shaping',true,'streaming',false,'searcherMode','hw','EbNoDb',0));
 names=fieldnames(c.fixed);for k=1:numel(names),c.fixed.(names{k})=true;end
 fx_log_reset;z=fixed_batch(c,0);r=b.records{1};
 assert(isequaln(z.decoded,r.decoded) && isequaln(z.decision,r.decision));
 assert(isequaln(fx_report,r.overflow));
 fprintf('ROBUSTNESS worker failure/resume, partial shard recovery, cap, manifest, direct serial oracle PASS\n');return
end
if strcmp(stage,'diagnose')
 job.batches=20;job.outputDir=fullfile(base,'diag2');
 b=fixed_sweep(job,'workers',2,'shardSize',10);a=load(fullfile(base,'bench1','result.mat'));
 for k=1:numel(b.records)
  r=b.records{k};assert(isequaln(r,a.result.records{(r.point-1)*200+r.batch+1}));
 end
 fprintf('DIAGNOSE N=2 60 batches match N=1 baseline PASS\n');return
end
if strcmp(stage,'clocks')
 job.ebno=0;job.batches=24;
 for n=[1 2 3 4 6 8]
  job.outputDir=sprintf('%s/clocks%d',base,n);b=fixed_sweep(job,'workers',n,'shardSize',1);
  if n==1,a=b;else,assert(isequaln(a,b));end
 end
 fprintf('CLOCKS N=1/2/3/4/6/8 paired 24 batches PASS\n');return
end
if strcmp(stage,'benchmark')
 for n=[1 4 6 8]
  job.outputDir=sprintf('%s/bench%d',base,n);fixed_sweep(job,'workers',n,'shardSize',10);
 end
 a=load(fullfile(base,'bench1','result.mat'));
 for n=[4 6 8]
  b=load(fullfile(base,sprintf('bench%d',n),'result.mat'));assert(isequaln(a.result,b.result));
 end
 fprintf('BENCHMARK numerical identity N=1/4/6/8 PASS\n');return
end
if strcmp(stage,'identity')
 job.configs={struct('pathDelays',[2;7]),struct('pathDelays',[2;7.5])};
 job.ebno=[Inf 0 2];job.batches=50;job.mode='identity';job.seedPolicy='legacy';
 job.outputDir=fullfile(base,'identity');r=fixed_sweep(job,'workers',6);
 assert(numel(r.records)==206);fprintf('IDENTITY 206 batches zero differences/overflows PASS\n');return
end
job.batches=4;job.ebno=[0 2];
job.outputDir=fullfile(base,'smoke1');a=fixed_sweep(job,'workers',1,'shardSize',3);
job.outputDir=fullfile(base,'smoke6');b=fixed_sweep(job,'workers',6,'shardSize',2);
assert(isequaln(a,b));b=fixed_sweep(job,'workers',4,'shardSize',2);assert(isequaln(a,b));
job.mode='float';job.outputDir=fullfile(base,'float1');a=fixed_sweep(job,'workers',1,'shardSize',3);
job.outputDir=fullfile(base,'float6');b=fixed_sweep(job,'workers',6,'shardSize',2);assert(isequaln(a,b));
fprintf('SMOKE fixed/float N=1 vs 6, shard=3 vs 2, resume N=4 PASS\n');
end
