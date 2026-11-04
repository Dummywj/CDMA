function diagnose_searcher_hw_attribution()
% Replay B timing and summarize paired shaped delay categories at 0--3 dB.
root=fileparts(mfilename('fullpath')); repo=fileparts(fileparts(root));
dest=fullfile(repo,'results','searcher-hw'); rows={}; details={};
assignin('base','cfg',struct()); cfg=init_syncrake(); grid=-4:.25:6;
sync=syncrake_step('SyncWalsh',syncrake_step('SyncRepeatInterleave',syncrake_step('SyncEncode',syncrake_step('SyncSource',0))));
archive=readtable(fullfile(repo,'results','syncrake','ber.csv'));
for eb=0:3
 k=find(grid==eb); cfg.EbNoDb=eb; cfg.noiseSeedOffset=k*100000;
 assignin('base','cfg',cfg); meta=zeros(6,1000);
 for batch=0:999
  t=batch*cfg.batchSeconds; bits=syncrake_step('TrafficSource',t);
  traffic=syncrake_step('TrafficWalsh',syncrake_step('Interleave',syncrake_step('ConvEncode',bits)));
  tx=syncrake_step('IQSpread',traffic+sync+cfg.pilotAmplitude);
  rx=syncrake_step('MatchFilter',syncrake_step('TwoPathAWGN',[tx;t]));
  out=syncrake_step('SyncSearch',rx); meta(:,batch+1)=real(out(end-5:end));
 end
 assert(sum(meta(1,:))==archive.SyncLocks(k));
 rows(end+1,:)=stats('B',eb,meta(2:3,:),meta(1,:),cfg,archive.BER(k)); %#ok<AGROW>
 fprintf('B replay Eb=%g: exact %.3f fallback %.3f\n',eb,rows{end,5},rows{end,7});
 for name={'C','C-hw','D','D-hw'}
  n=name{1}; folder=fullfile(repo,'results','syncrake-shaping',n);
  if endsWith(n,'-hw'), folder=fullfile(dest,n); end
  a=load(fullfile(folder,'sweep.mat')); assert(height(a.results)>=k);
  delay=a.searcherDelays(:,:,k); locks=a.locks(:,k).';
  rows(end+1,:)=stats(n,eb,delay,locks,a.cfg,a.results.BER(k)); %#ok<AGROW>
  err=abs(delay-a.cfg.pathDelaySamples)/a.cfg.samplesPerChip;
  fallback=delay(1,:)==delay(2,:);
  category=ones(1,1000); category(any(err>0,1))=2;
  category(any(err>.25,1))=3; category(fallback)=4;
  for group=1:4
   mask=category==group; nBatch=nnz(mask); errors=sum(a.batchErrors(mask,k));
   conditional=NaN; if nBatch>0, conditional=errors/(768*nBatch); end
   details(end+1,:)={n,eb,group,nBatch,errors,conditional}; %#ok<AGROW>
  end
 end
end
writetable(cell2table(rows,'VariableNames',{'Case','EbNo_dB','BER','LockRate','ExactRate', ...
 'WithinQuarterRate','FallbackRate','AnySelectedOffRayRate','GrossPairErrorRate','MAE_chips'}),fullfile(dest,'attribution.csv'));
writetable(cell2table(details,'VariableNames',{'Case','EbNo_dB','Category','Batches','BitErrors','ConditionalBER'}),fullfile(dest,'attribution-categories.csv'));
end
function row=stats(name,eb,delay,locks,cfg,ber)
truth=cfg.pathDelaySamples; err=abs(delay-truth)/cfg.samplesPerChip;
off1=min(abs(delay(1,:)-truth),[],1)>cfg.samplesPerChip*.25;
off2=min(abs(delay(2,:)-truth),[],1)>cfg.samplesPerChip*.25;
row={name,eb,ber,mean(locks),mean(all(err==0,1)),mean(all(err<=.25,1)), ...
 mean(delay(1,:)==delay(2,:)),mean(off1|off2),mean(any(err>.25,1)),mean(err(:))};
end
