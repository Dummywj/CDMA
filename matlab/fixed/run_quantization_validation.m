function run_quantization_validation(phase,batches,snrs,levels)
% Pair the actual production front end with independent-frame vector decoding.
if nargin<1,phase='combined';end
if nargin<2,batches=200;end
if nargin<3,snrs=1.5:.25:3;end
if nargin<4,levels=[6 2 4 3 4 4 8];end
out=fullfile('results/fixed/quantization',phase);if ~isfolder(out),mkdir(out);end
o=fixed_quant_config('selected',levels);tasks={};
for d=[7 7.5]
 for snr=snrs
  for first=0:20:batches-1
   tasks{end+1}=struct('delay',d,'snr',snr,'first',first,'last',min(first+19,batches-1),'overrides',o); %#ok<AGROW>
  end
 end
end
file=fullfile(out,'study.mat');
if isfile(file),old=load(file);assert(isequaln(old.tasks,tasks),'Existing study differs');else,save(file,'tasks','levels','phase');end
n=4;save(fullfile(out,'dispatch.mat'),'n');
root=fileparts(fileparts(fileparts(mfilename('fullpath'))));
cmd=sprintf('python3 scripts/fixed_sweep_pool.py --root "%s" --output "%s" --workers 4 --entry quantization_validation_worker --matlab "%s/bin/matlab"',root,out,matlabroot);
assert(system(cmd)==0,'Validation worker failed');
end
