function result = fixed_sweep(job,varargin)
% Step-4 sweep entry: independent, nice single-thread MATLAB processes.
% job.configs: cell of init_syncrake overrides; job.ebno; job.batches;
% job.outputDir; optional mode ('fixed','float','identity'), seedPolicy.
p=inputParser;addParameter(p,'workers',4);addParameter(p,'shardSize',10);parse(p,varargin{:});
n=p.Results.workers;s=p.Results.shardSize;
validateattributes(n,{'numeric'},{'scalar','integer','>=',1,'<=',8});
validateattributes(s,{'numeric'},{'scalar','integer','positive'});
root=fileparts(fileparts(fileparts(mfilename('fullpath'))));
addpath(fullfile(root,'matlab','syncrake'));
if ~isfield(job,'mode'),job.mode='fixed';end
assert(ismember(job.mode,{'fixed','float','identity'}));
if ~isfield(job,'configs'),job.configs={struct()};end
assert(iscell(job.configs) && ~isempty(job.configs) && ...
 all(cellfun(@(x) isstruct(x) && isscalar(x),job.configs)), ...
 'configs must be a nonempty cell array of scalar override structs');
if ~isfield(job,'seedPolicy'),job.seedPolicy='point';end
assert(ismember(job.seedPolicy,{'point','legacy'}));
validateattributes(job.ebno,{'numeric'},{'vector','real','nonempty','nonnan'});
validateattributes(job.batches,{'numeric'},{'scalar','integer','positive','<=',100000});
if ~isfolder(job.outputDir),mkdir(job.outputDir);end
out=char(java.io.File(job.outputDir).getCanonicalPath());
% Lock the whole run; interrupted runs require explicit removal of this lock.
lock=fullfile(out,'.runner.lock');assert(java.io.File(lock).mkdir(),'Output directory is locked: %s',lock);
cleanup=onCleanup(@() rmdir(lock));
job=rmfield(job,'outputDir');points={};
for c=1:numel(job.configs)
 for e=1:numel(job.ebno)
  o=job.configs{c};o.EbNoDb=job.ebno(e);o.noiseEnabled=isfinite(o.EbNoDb);
  if ~isfield(o,'shaping'),o.shaping=true;end
  if ~isfield(o,'streaming'),o.streaming=false;end
  if ~isfield(o,'searcherMode'),o.searcherMode='hw';end
  if strcmp(job.seedPolicy,'point'),o.noiseSeedOffset=numel(points)*100000;end
  assignin('base','cfg',struct());cfg=init_syncrake(o);
  if ~strcmp(job.mode,'float') && ~isfield(o,'fixed')
   names=fieldnames(cfg.fixed);for k=1:numel(names),cfg.fixed.(names{k})=true;end
  end
  if strcmp(job.mode,'float')
   names=fieldnames(cfg.fixed);for k=1:numel(names),cfg.fixed.(names{k})=false;end
   if isfield(cfg,'viterbi'),cfg.viterbi.mode='float';end
  end
  count=job.batches;if strcmp(job.mode,'identity') && isinf(o.EbNoDb),count=3;end
  assert(cfg.seed+100000+cfg.noiseSeedOffset+count-1<=2^32-1,'Seed exceeds uint32');
  points{end+1}=struct('cfg',cfg,'count',count); %#ok<AGROW>
 end
end
manifest=struct('version',1,'job',job,'points',{points},'shardSize',s);
manifestPath=fullfile(out,'manifest.mat');
if isfile(manifestPath)
 old=load(manifestPath);assert(isequaln(old.manifest,manifest),'Resume job/shard size mismatch: use a new output directory');
else
 save(manifestPath,'manifest');
end
shards=[];
for k=1:numel(points)
 for first=0:s:points{k}.count-1
  shards(end+1,:)=[k first min(first+s-1,points{k}.count-1)]; %#ok<AGROW>
 end
end
save(fullfile(out,'dispatch.mat'),'shards','n');
cmd=sprintf('python3 %s --root %s --output %s --workers %d --matlab %s', ...
 shellquote(fullfile(root,'scripts','fixed_sweep_pool.py')),shellquote(root),shellquote(out),n,shellquote(fullfile(matlabroot,'bin','matlab')));
status=system(cmd);assert(status==0,'Worker failure; see %s/logs (rerun to resume)',out);
result=fixed_sweep_merge(out);
end
function q=shellquote(x)
q=['''' strrep(x,'''','''"''"''') ''''];
end
