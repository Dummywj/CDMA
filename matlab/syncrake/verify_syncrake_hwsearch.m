function verify_syncrake_hwsearch()
% Verify pilot-only references, noiseless tolerance, and legacy equivalence.
root=fileparts(mfilename('fullpath')); addpath(root);
hadCfg=evalin('base',"exist('cfg','var') ~= 0"); previous=[];
if hadCfg, previous=evalin('base','cfg'); end
cleanup=onCleanup(@() restore_cfg(hadCfg,previous));
assignin('base','cfg',struct());
stream=RandStream('mt19937ar','Seed',94713);
for second=[7 7.5]
 cfg=init_syncrake(struct('shaping',true,'pathDelays',[2;second], ...
  'searcherMode','hw','noiseEnabled',false));
 for batch=0:9
  t=batch*cfg.batchSeconds;
  bits=syncrake_step('TrafficSource',t);
  traffic=syncrake_step('TrafficWalsh',syncrake_step('Interleave',syncrake_step('ConvEncode',bits)));
  payload=double(rand(stream,96,1)>=0.5);
  if batch==0, payload=syncrake_step('SyncSource',0); end
  sync=syncrake_step('SyncWalsh',syncrake_step('SyncRepeatInterleave',syncrake_step('SyncEncode',payload)));
  tx=syncrake_step('IQSpread',traffic+sync+cfg.pilotAmplitude);
  rx=syncrake_step('MatchFilter',syncrake_step('TwoPathAWGN',[tx;t]));
  searched=syncrake_step('SyncSearch',rx); meta=real(searched(end-5:end));
  assert(meta(1)==1 && all(abs(meta(2:3)-cfg.pathDelaySamples)<=1));
  soft=syncrake_step('RakeTraffic',syncrake_step('PilotEstimate',searched));
  decoded=syncrake_step('Viterbi',syncrake_step('Deinterleave',soft));
  assert(isequal(bits,decoded));
  % Poison sync reference fields: hardware search must not read any of them.
  poisoned=cfg; poisoned.syncAmplitude=NaN; poisoned.syncWalsh=NaN;
  poisoned.syncPermutation=NaN; poisoned.trellis=struct();
  assignin('base','cfg',poisoned);
  assert(isequal(searched,syncrake_step('SyncSearch',rx)));
  assignin('base','cfg',cfg);
  % Missing mode emulates the original dispatch; explicit legacy is identical.
  old=rmfield(cfg,'searcherMode'); assignin('base','cfg',old);
  expected=syncrake_step('SyncSearch',rx);
  old.searcherMode='legacy'; assignin('base','cfg',old);
  assert(isequal(expected,syncrake_step('SyncSearch',rx)));
  assignin('base','cfg',cfg);
 end
 fprintf('HW noiseless [2 %.1f]: 10 batches, 0/7680 bit errors, both delays within 1 sample; random sync and poisoned reference checks passed.\n',second);
end
% Zero input must not lock, even though both sides of the inequality are zero.
meta=syncrake_hwsearch(zeros(cfg.rxSamples,1),cfg); assert(meta(1)==0);
fprintf('HW Searcher verification passed: legacy dispatch bit-exact, zero input unlocked.\n');
end
function restore_cfg(hadCfg,previous)
if hadCfg, assignin('base','cfg',previous); else, evalin('base','clear cfg'); end
end
