function collect_ranges(batches,delays,snrs,dest)
% Full-grid floating reference with bounded-memory streaming probes.
if nargin<1,batches=200;end
if nargin<2,delays=[7 7.5];end
if nargin<3,snrs=[-4 0 2 4 6];end
if nargin<4,dest='results/fixed/ranges';end
addpath('matlab/syncrake');if ~isfolder(dest),mkdir(dest);end
range_probe('reset',[]);
for d=delays
 for snr=snrs
  assignin('base','cfg',struct());
  c=init_syncrake(struct('shaping',true,'streaming',false,'searcherMode','hw','pathDelays',[2;d], ...
   'noiseEnabled',true,'EbNoDb',snr,'seed',20261018));
  for b=0:batches-1
   n=fixed_batch(c,b);float_probes(n,c);
   if mod(b+1,10)==0,fprintf('Ranges d=%g snr=%g %d/%d\n',d,snr,b+1,batches);end
  end
  stats=range_probe('report',[]);save(fullfile(dest,'histograms.mat'),'stats','batches','d','snr');
 end
end
keys=fieldnames(stats.nodes);rows=cell(numel(keys),8);
for k=1:numel(keys)
 q=stats.nodes.(keys{k});sigma=sqrt(max(0,q.sum2/q.n-(q.sum/q.n)^2));
 cumulative=cumsum(q.hist);p999=stats.edges(find(cumulative>=q.n*.999,1)+1);p9999=stats.edges(find(cumulative>=q.n*.9999,1)+1);
 rows(k,:)={q.name,q.n,q.max,sigma,p999,p9999,max(1,ceil(log2(max(q.max,eps)))+2),4*sigma};
end
writetable(cell2table(rows,'VariableNames',{'Node','Count','MaxAbs','Std','P999Upper','P9999Upper','IntegerBits','FourSigmaClip'}),fullfile(dest,'ranges.csv'));
fprintf('Ranges completed: %d batches, %d numeric nodes.\n',numel(delays)*numel(snrs)*batches,numel(keys));
end
