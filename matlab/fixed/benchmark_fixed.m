function benchmark_fixed()
%BENCHMARK_FIXED Paired single-thread float/frozen/new timings and profiles.
addpath('matlab/syncrake');root=fileparts(mfilename('fullpath'));
threads=maxNumCompThreads(1);cleanup=onCleanup(@()maxNumCompThreads(threads));
assignin('base','cfg',struct());c=init_syncrake(struct('shaping',true,'streaming',false,'searcherMode','hw','EbNoDb',2));
f=c;names=fieldnames(f.fixed);for k=1:numel(names),f.fixed.(names{k})=true;end
fx_strict(false);fx_trace('stop');times=zeros(3,3);
for b=0:2
 addpath(root,'-begin');tic;a=fixed_batch(c,b);times(b+1,1)=toc;
 addpath(fullfile(root,'legacy'),'-begin');fx_log_reset;tic;old=fixed_batch(f,b);times(b+1,2)=toc;ro=fx_report;
 rmpath(fullfile(root,'legacy'));addpath(root,'-begin');fx_log_reset;tic;z=fixed_batch(f,b);times(b+1,3)=toc;rn=fx_report;
 assert(isequaln(old,z) && isequaln(ro,rn));assert(isequal(a.decoded,z.decoded) && all(rn.Count==0));
end
writetable(array2table(times,'VariableNames',{'FloatSeconds','OldFixedSeconds','NewFixedSeconds'}),'results/fixed/perf/runtime.csv');
fprintf('Single-thread mean: float %.6f, old fixed %.6f, new fixed %.6f s/batch; fixed speedup %.2fx.\n',mean(times),mean(times(:,2))/mean(times(:,3)));
profile clear;profile on;fx_log_reset;fixed_batch(f,0);profile off;
p=profile('info');save('results/fixed/perf/profile.mat','p');
t=struct2table(p.FunctionTable);t=sortrows(t,'TotalTime','descend');t=t(1:min(10,height(t)),{'FunctionName','NumCalls','TotalTime'});
disp(t);writetable(t,'results/fixed/perf/profile-top10.csv');
fx_strict(true);profile clear;profile on;fx_log_reset;fixed_batch(f,0);profile off;
p=profile('info');names={p.FunctionTable.FunctionName};idx=contains(names,'fx_exact');
assert(any(idx) && sum([p.FunctionTable(idx).NumCalls])>0);fprintf('Strict dynamic fx_exact calls: %d\n',sum([p.FunctionTable(idx).NumCalls]));
save('results/fixed/perf/strict-profile.mat','p');fx_strict(false);
end
