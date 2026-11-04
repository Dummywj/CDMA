function audit_syncrake_hwresults()
% Validate completed sweeps and compute paired batch BER differences.
root=fileparts(mfilename('fullpath')); repo=fileparts(fileparts(root));
dest=fullfile(repo,'results','searcher-hw'); rows={};
for name={'C','D'}
 a=load(fullfile(repo,'results','syncrake-shaping',name{1},'sweep.mat'));
 b=load(fullfile(dest,[name{1} '-hw'],'sweep.mat'));
 assert(isequal(a.ebnoGrid,b.ebnoGrid) && isequal(a.seedIndices,b.seedIndices));
 fields={'seed','pathDelays','pathGains','noiseSeedOffset','pn','matchFilterTaps', ...
  'trafficAmplitude','syncAmplitude','pilotAmplitude'};
 for f=fields, assert(isequal(a.cfg.(f{1}),b.cfg.(f{1}))); end
 assert(b.numBatches==1000 && height(b.results)==41 && height(b.timing)==41);
 assert(isequal(sum(b.batchErrors,1).',b.results.BitErrors));
 assert(isequal(sum(b.locks,1).',b.results.SyncLocks));
 for k=1:41
  delta=(b.batchErrors(:,k)-a.batchErrors(:,k))/768;
  se=std(delta)/sqrt(1000); truth=b.cfg.pathDelaySamples;
  delay=b.searcherDelays(:,:,k); err=delay-truth;
  % The strongest path is not archived separately; report both-ray misses.
  gross=all(abs(delay(1,:)-truth)>1,1) & all(abs(delay(2,:)-truth)>1,1);
  fallback=delay(1,:)==delay(2,:);
  assert(abs(mean(all(err==0,1))-b.timing.ExactDelayRate(k))<1e-12);
  rows(end+1,:)={name{1},b.ebnoGrid(k),mean(delta),se,mean(delta)-1.96*se, ...
   mean(delta)+1.96*se,mean(gross & b.locks(:,k).'),mean(fallback)}; %#ok<AGROW>
 end
 fprintf('%s-hw audited: 41 points, 1000 batches/point, seeds and channel paired, archived counts consistent, %.1f total sweep seconds.\n',name{1},b.totalElapsedSeconds);
end
writetable(cell2table(rows,'VariableNames',{'Case','EbNo_dB','PairedBERDelta','PairedSE', ...
 'CI95Lower','CI95Upper','BothRaysMissedAndLockedRate','FallbackRate'}),fullfile(dest,'paired.csv'));
end
