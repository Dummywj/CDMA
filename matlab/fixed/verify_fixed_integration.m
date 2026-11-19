function verify_fixed_integration(batches,delays,snrs,dest)
% Paired production-path comparison; stop at the first differing decoded bit.
if nargin<1, batches=50; end
if nargin<2,delays=[7 7.5];end
if nargin<3,snrs=[Inf 0 2];end
if nargin<4,dest='results/fixed/identity';end
addpath('matlab/syncrake');if ~isfolder(dest),mkdir(dest);end
rows={}; errors=struct();
for d=delays
 for snr=snrs
  assignin('base','cfg',struct());
  c=init_syncrake(struct('shaping',true,'streaming',false,'searcherMode','hw','pathDelays',[2;d], ...
   'noiseEnabled',isfinite(snr),'EbNoDb',snr,'seed',20261018));
  f=c; names=fieldnames(f.fixed); for k=1:numel(names),f.fixed.(names{k})=true;end
  count=batches; if isinf(snr),count=3;end
  for b=0:count-1
   tic; a=fixed_batch(c,b); tf=toc;
   golden=sprintf('results/fixed/golden/d%g_snr%g_b%d.mat',d,snr,b);
   if isfile(golden),g=load(golden);assert(isequaln(a,g.nodes),'Float golden changed');end
   fx_log_reset; threads=maxNumCompThreads(1); tic; z=fixed_batch(f,b); tq=toc; maxNumCompThreads(threads); report=fx_report;
   assert(all(report.Count==0),'Overflow');
   assert(isequal(a.decision([1:3 6]),z.decision([1:3 6])),'Searcher decision differs');
   assert(isequal(a.decoded,z.decoded),'Decoded bits differ: d=%g snr=%g batch=%d',d,snr,b);
   if isinf(snr),assert(isequal(z.bits,z.decoded));end
   % Undo only the documented positive Rake scale for error diagnostics.
   z.soft=z.soft/sum(abs(z.h).^2);
   ns=fieldnames(a);
   for k=1:numel(ns)
    key=ns{k}; v=a.(key); e=z.(key)-v;
    if ~isfield(errors,key),errors.(key)=[0 0 0];end
    q=errors.(key);errors.(key)=[max(q(1),max(abs(e(:)))) q(2)+sum(abs(v(:)).^2) q(3)+sum(abs(e(:)).^2)];
   end
   rows(end+1,:)={d,snr,b,tf,tq,0}; %#ok<AGROW>
   fprintf('Identity d=%g snr=%g batch=%d float=%.3fs fixed=%.3fs PASS\n',d,snr,b,tf,tq);
   writetable(cell2table(rows,'VariableNames',{'Delay','EbNo','Batch','FloatSeconds','FixedSeconds','BitDifferences'}),fullfile(dest,'batches.csv'));
  end
 end
end
ns=fieldnames(errors); eRows=cell(numel(ns),3);
for k=1:numel(ns),v=errors.(ns{k});eRows(k,:)={ns{k},v(1),10*log10(v(2)/v(3))};end
writetable(cell2table(eRows,'VariableNames',{'Node','MaxAbsError','SQNRdB'}),fullfile(dest,'errors.csv'));
writetable(report,fullfile(dest,'overflow-last.csv'));
save(fullfile(dest,'errors.mat'),'errors');
fprintf('Wide identity: %d batches passed, zero bit differences and overflows.\n',size(rows,1));
end
