function verify_syncrake_hwarchive()
% Check legacy dispatch against archived shaped Monte Carlo observations.
root=fileparts(mfilename('fullpath')); repo=fileparts(fileparts(root));
for name={'C','D'}
 a=load(fullfile(repo,'results','syncrake-shaping',name{1},'sweep.mat'));
 cfg=a.cfg; cfg.searcherMode='legacy'; cfg.noiseEnabled=true;
 k=find(a.ebnoGrid==2); cfg.EbNoDb=2; cfg.noiseSeedOffset=a.seedIndices(k)*100000;
 assignin('base','cfg',cfg); cfg=init_syncrake();
 sync=syncrake_step('SyncWalsh',syncrake_step('SyncRepeatInterleave',syncrake_step('SyncEncode',syncrake_step('SyncSource',0))));
 for batch=0:9
  t=batch*cfg.batchSeconds; bits=syncrake_step('TrafficSource',t);
  traffic=syncrake_step('TrafficWalsh',syncrake_step('Interleave',syncrake_step('ConvEncode',bits)));
  tx=syncrake_step('IQSpread',traffic+sync+cfg.pilotAmplitude);
  rx=syncrake_step('MatchFilter',syncrake_step('TwoPathAWGN',[tx;t]));
  search=syncrake_step('SyncSearch',rx); meta=real(search(end-5:end));
  soft=syncrake_step('RakeTraffic',syncrake_step('PilotEstimate',search));
  decoded=syncrake_step('Viterbi',syncrake_step('Deinterleave',soft));
  assert(isequal(meta(2:3),a.searcherDelays(:,batch+1,k)));
  assert(meta(1)==a.locks(batch+1,k));
  assert(nnz(decoded~=bits)==a.batchErrors(batch+1,k));
 end
 fprintf('Legacy archive %s: 10 batches at 2 dB match delays, locks and bit-error counts exactly.\n',name{1});
end
end
