function study_soft_range(batches)
% Jointly characterize reliability width, scale, and prequantization precision.
if nargin<1,batches=200;end
out='results/fixed/quantization/soft-range';if ~isfolder(out),mkdir(out);end
candidates=[6 4 6;6 8 6;7 8 6;7 16 6;8 16 6;8 32 8];tasks={};
for d=[7 7.5]
 for snr=[1.75 2 2.5]
  tasks{end+1}=struct('delay',d,'snr',snr,'batches',batches,'candidates',candidates); %#ok<AGROW>
 end
end
file=fullfile(out,'study.mat');
if isfile(file),old=load(file);assert(isequaln(old.tasks,tasks),'Existing soft study differs');else,save(file,'tasks');end
n=4;save(fullfile(out,'dispatch.mat'),'n');
root=fileparts(fileparts(fileparts(mfilename('fullpath'))));
cmd=sprintf('python3 scripts/fixed_sweep_pool.py --root "%s" --output "%s" --workers 4 --entry quantization_soft_worker --matlab "%s/bin/matlab"',root,out,matlabroot);
assert(system(cmd)==0,'Soft range worker failed');
end
