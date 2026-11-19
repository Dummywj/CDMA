function run_quantization_validation(phase,batches,snrs,levels,options)
% Compare candidate BER and the floating-point baseline on identical batches.
if nargin<1,phase='combined';end
if nargin<2,batches=200;end
if nargin<3,snrs=1.5:.25:3;end
if nargin<4,levels=[6 2 4 3 4 4 8];end
if nargin<5,options=struct();end
if ~isfield(options,'workers'),options.workers=4;end
if ~isfield(options,'reuseFloat'),options.reuseFloat=false;end
if ~isfield(options,'delays'),options.delays=[7 7.5];end
assert(~isempty(options.delays) && all(ismember(options.delays,[7 7.5])) && ...
 numel(unique(options.delays))==numel(options.delays),'Expected C/D channel delays');
validateattributes(options.workers,{'numeric'},{'scalar','integer','>=',1,'<=',8});
validateattributes(options.reuseFloat,{'logical'},{'scalar'});

out=fullfile('results/fixed/quantization',phase);
if ~isfolder(out),mkdir(out);end
o=fixed_quant_config('selected',levels);
tasks={};
for d=options.delays(:).'
 if options.reuseFloat
  addpath('matlab/syncrake');
  archive=load_float_archive(d);
 end
 for snr=snrs
  if options.reuseFloat
   col=find(archive.ebnoGrid==snr);
   assert(isscalar(col) && archive.numBatches>=batches, ...
    'Archived float results do not cover delay %g, Eb/N0 %g or %d batches',d,snr,batches);
   assert(archive.seedIndices(col)==round(1+(snr+4)*4),'Float archive noise seeds differ');
  end
  for first=0:20:batches-1
   last=min(first+19,batches-1);
   t=struct('delay',d,'snr',snr,'first',first,'last',last,'overrides',o);
   if options.reuseFloat
    b=first+1:last+1;
    t.floatErrors=archive.batchErrors(b,col);
    t.floatLocked=archive.locks(b,col);
   end
   tasks{end+1}=t; %#ok<AGROW>
  end
 end
end
if options.reuseFloat
 % Keep the same completed-batch prefix across all Eb/N0 points as work advances.
 [~,order]=sort(cellfun(@(t)t.first,tasks));
 tasks=tasks(order);
end
file=fullfile(out,'study.mat');
if isfile(file)
 old=load(file);
 assert(isequaln(old.tasks,tasks),'Existing study differs');
else
 save(file,'tasks','levels','phase');
end
n=options.workers;
save(fullfile(out,'dispatch.mat'),'n');
root=fileparts(fileparts(fileparts(mfilename('fullpath'))));
cmd=sprintf(['python3 scripts/fixed_sweep_pool.py --root "%s" --output "%s" --workers %d ' ...
 ' --entry quantization_validation_worker --matlab "%s/bin/matlab"'],root,out,n,matlabroot);
assert(system(cmd)==0,'Validation worker failed');
end

function archive=load_float_archive(delay)
caseName='C';
if delay==7.5,caseName='D';end
file=fullfile('results','searcher-hw',[caseName '-hw'],'sweep.mat');
archive=load(file,'cfg','numBatches','batchErrors','locks','ebnoGrid','seedIndices');
assignin('base','cfg',struct());
cfg=init_syncrake(struct('shaping',true,'streaming',false,'searcherMode','hw','pathDelays',[2;delay]));
pairedFields={'seed','pathDelays','pathGains','samplesPerChip','matchFilterTaps', ...
 'searcherMode','searcherNc','searcherM','searcherThreshold','searchMinDelaySamples', ...
 'searchMaxDelaySamples','minPathSeparationSamples','forceIntegerChipTiming', ...
 'pn','trafficPermutation','trafficWalsh','syncPermutation','syncWalsh', ...
 'trellis','syncAmplitude','pilotAmplitude','trafficAmplitude'};
for k=1:numel(pairedFields)
 key=pairedFields{k};
 assert(isequal(cfg.(key),archive.cfg.(key)),'Float archive differs at %s',key);
end
end
