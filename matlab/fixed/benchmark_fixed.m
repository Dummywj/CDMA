function benchmark_fixed()
% Paired runtime samples with identical single-thread execution settings.
addpath('matlab/syncrake');threads=maxNumCompThreads(1);cleanup=onCleanup(@()maxNumCompThreads(threads));
assignin('base','cfg',struct());c=init_syncrake(struct('shaping',true,'searcherMode','hw','EbNoDb',2));
f=c;names=fieldnames(f.fixed);for k=1:numel(names),f.fixed.(names{k})=true;end
times=zeros(3,2);
for b=0:2
 tic;a=fixed_batch(c,b);times(b+1,1)=toc;
 fx_log_reset;tic;z=fixed_batch(f,b);times(b+1,2)=toc;
 assert(isequal(a.decoded,z.decoded));r=fx_report;assert(all(r.Count==0));
end
writetable(array2table(times,'VariableNames',{'FloatSeconds','FixedSeconds'}),'results/fixed/runtime.csv');
fprintf('Single-thread runtime mean: float %.6f s, fixed %.6f s; ratio %.2f.\n',mean(times(:,1)),mean(times(:,2)),mean(times(:,2))/mean(times(:,1)));
end
