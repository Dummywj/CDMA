function run_quantization_study(phase,batches)
% Reproducible stage-isolated and cumulative characterization, four workers.
if nargin<1,phase='screen';end
if nargin<2,batches=3;end
out=fullfile('results/fixed/quantization',phase);if ~isfolder(out),mkdir(out);end
stages={'tx','adc','mf','search','pilot','rake','soft'};
values={[8 6 4 2],[6 5 4 3],[8 6 4 2],[8 6 4 2],[12 10 8 6],[10 8 6 4],[8 7 6 5 4]};
if strcmp(phase,'refine')
 values={[5 4],[3 2],[5 4],[3 2],[5 4],[4 3],[7 6]};
end
if startsWith(phase,'confirm'),values={6,2,4,3,4,4,6};end
snrs=[2 2.5];if contains(phase,'low'),snrs=1.75;end
if strcmp(phase,'soft-final'),values={7};stages={'soft'};snrs=[1.75 2 2.5];end
tasks={};
for d=[7 7.5]
 for snr=snrs
  for s=1:numel(stages)
   tasks{end+1}=struct('stage',stages{s},'values',values{s},'delay',d,'snr',snr,'batches',batches); %#ok<AGROW>
  end
 end
end
file=fullfile(out,'study.mat');
if isfile(file),old=load(file);assert(isequaln(old.tasks,tasks),'Existing study differs');else,save(file,'tasks','phase');end
n=4;save(fullfile(out,'dispatch.mat'),'n');
root=fileparts(fileparts(fileparts(mfilename('fullpath'))));
cmd=sprintf('python3 scripts/fixed_sweep_pool.py --root "%s" --output "%s" --workers 4 --entry quantization_worker --matlab "%s/bin/matlab"',root,out,matlabroot);
assert(system(cmd)==0,'Quantization worker failed');
end
