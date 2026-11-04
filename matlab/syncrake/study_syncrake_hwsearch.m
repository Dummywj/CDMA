function study_syncrake_hwsearch(caseName)
% Reuse each received waveform across all parameter hypotheses.
root=fileparts(mfilename('fullpath')); repo=fileparts(fileparts(root));
dest=fullfile(repo,'results','searcher-hw');
assignin('base','cfg',struct());
d=[2;7]; if strcmp(caseName,'D'), d(2)=7.5; end
cfg=init_syncrake(struct('shaping',true,'pathDelays',d,'searcherMode','hw'));
sync=syncrake_step('SyncWalsh',syncrake_step('SyncRepeatInterleave', ...
    syncrake_step('SyncEncode',syncrake_step('SyncSource',0))));
params=[];
for nc=[256 512 1024 2048]
 for n=[4096 16384 32768 65536 98304]
  for t=[2 3 4 6 8], params(end+1,:)=[nc n/nc t]; end %#ok<AGROW>
 end
end
rows=[]; counts=zeros(size(params,1),6);
for eb=[-4 -2 0 2 4]
 counts(:)=0; cfg.EbNoDb=eb; cfg.noiseSeedOffset=(1+(eb+4)*4)*100000;
 assignin('base','cfg',cfg); timer=tic;
 for batch=0:199
  time=batch*cfg.batchSeconds;
  bits=syncrake_step('TrafficSource',time);
  traffic=syncrake_step('TrafficWalsh',syncrake_step('Interleave',syncrake_step('ConvEncode',bits)));
  tx=syncrake_step('IQSpread',traffic+sync+cfg.pilotAmplitude);
  rx=syncrake_step('MatchFilter',syncrake_step('TwoPathAWGN',[tx;time]));
  base=zeros(384,49);
  for tau=0:48
   z=rx(tau+(1:4:98304*4)).*conj(cfg.pn);
   base(:,tau+1)=sum(reshape(z,256,[]),1).';
  end
  for k=1:size(params,1)
   cfg.searcherNc=params(k,1); cfg.searcherM=params(k,2); cfg.searcherThreshold=params(k,3);
   z=reshape(base(1:cfg.searcherNc/256*cfg.searcherM,:),cfg.searcherNc/256,cfg.searcherM,49);
   z=sum(z,1); metric=reshape(sum(real(z).^2+imag(z).^2,2),49,1);
   meta=syncrake_hwdecision(metric,cfg); err=abs(meta(2:3)-cfg.pathDelaySamples);
   % False lock: strongest accepted peak farther than one sample from either ray.
   falseLock=meta(1) && min(abs(meta(6)-cfg.pathDelaySamples))>1;
   counts(k,:)=counts(k,:)+[meta(1) falseLock all(err==0) all(err<=1) mean(err)/4 meta(2)==meta(3)];
  end
 end
 rows=[rows;[repmat(eb,size(params,1),1) params counts/200]]; %#ok<AGROW>
 tab=array2table(rows,'VariableNames',{'EbNo_dB','Nc','M','T','LockRate','FalseLockRate','ExactRate','WithinQuarterRate','MAE_chips','FallbackRate'});
 writetable(tab,fullfile(dest,['study-' caseName '.csv']));
 fprintf('%s Eb=%g study complete %.1f seconds\n',caseName,eb,toc(timer));
end
end
