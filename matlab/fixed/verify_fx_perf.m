function verify_fx_perf(mode)
%VERIFY_FX_PERF Frozen-library comparison, including streaming node digests.
if nargin<1,mode='new';end
addpath('matlab/syncrake');root=fileparts(mfilename('fullpath'));
legacy=fullfile(root,'legacy');dest='results/fixed/perf';
threads=maxNumCompThreads(1);cleanup=onCleanup(@()maxNumCompThreads(threads));
for narrow=[false true]
 assignin('base','cfg',struct());c=init_syncrake(struct('shaping',true,'streaming',false,'searcherMode','hw','EbNoDb',2));
 ns=fieldnames(c.fixed);for k=1:numel(ns),c.fixed.(ns{k})=true;end
 if narrow
  c.fx.signal=fx_fmt(8,6);c.fx.coef=fx_fmt(10,8);c.fx.acc=fx_fmt(30,6);c.fx.energy=fx_fmt(30,6);c.fx.soft=fx_fmt(8,6);
 end
 if strcmp(mode,'old')
  addpath(legacy,'-begin');
 else
  fx_strict(strcmp(mode,'strict'));fx_debug('reset');
 end
 fx_log_reset;fx_trace('start');tic;nodes=fixed_batch(c,0);seconds=toc;report=fx_report;trace=fx_trace('report');fx_trace('stop');
 file=fullfile(dest,sprintf('chain_%s_%d.mat',mode,narrow));save(file,'nodes','report','trace','seconds');
 if ~strcmp(mode,'old')
  ref=load(fullfile(dest,sprintf('chain_old_%d.mat',narrow)));
  assert(isequaln(nodes,ref.nodes),'Stage arrays differ');
  assert(isequaln(report,ref.report),'Overflow reports differ');
  assert(isequaln(trace,ref.trace),'Internal node digests differ');
  if narrow,assert(sum(report.Count)>0);else,assert(sum(report.Count)==0);end
  debug=fx_debug('report');writetable(debug,fullfile(dest,sprintf('paths_%s_%d.csv',mode,narrow)));
 end
 fprintf('Chain %s narrow=%d: %d stage arrays, %d overflow nodes, %d internal streams, overflows=%d, %.3f s PASS\n',mode,narrow,numel(fieldnames(nodes)),height(report),size(trace,1),sum(report.Count),seconds);
end
fx_strict(false);
end
