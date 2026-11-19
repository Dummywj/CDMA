function nodes = fixed_batch(cfg,batch,decode)
% Execute production stages and retain reproducible numeric interfaces.
if nargin<3,decode=true;end
% The s(38,22) baseline and its goldens use the legacy unscaled waveform (streaming=false).
assert(cfg.txScale==1,'fixed_batch expects txScale=1; init_syncrake with streaming=false');
assignin('base','cfg',cfg); t=batch*cfg.batchSeconds;
nodes.bits=syncrake_step('TrafficSource',t);
a=syncrake_step('TrafficWalsh',syncrake_step('Interleave',syncrake_step('ConvEncode',nodes.bits)));
b=syncrake_step('SyncWalsh',syncrake_step('SyncRepeatInterleave',syncrake_step('SyncEncode',syncrake_step('SyncSource',0))));
if isfield(cfg,'fixed')
 s=syncrake_step('ChannelSum',[a;b;syncrake_step('PilotWalsh',cfg.pilotAmplitude)]);
else
 s=a+b+cfg.pilotAmplitude;
end
nodes.txChips=s.*cfg.pn;
if isfield(cfg,'fixed') && cfg.fixed.Tx
 nodes.txChips=double(fx_cmul(fx_node(s,fixed_fmt(cfg,'tx.input',cfg.fx.signal),'tx.input'),fx_node(cfg.pn,fixed_fmt(cfg,'tx.pn',cfg.fx.coef),'tx.pn'),fixed_fmt(cfg,'tx.spread',cfg.fx.signal),'tx.spread'));
end
nodes.txFIR=syncrake_step('IQSpread',s);
nodes.channel=syncrake_step('TwoPathAWGN',[nodes.txFIR;t]);
nodes.mf=syncrake_step('MatchFilter',nodes.channel);
[nodes.decision,nodes.metric]=syncrake_hwsearch(nodes.mf,cfg);
p=syncrake_step('PilotEstimate',[nodes.mf;nodes.decision]); nodes.h=p(end-1:end);
for k=1:2
 nodes.(sprintf('finger%d',k))=nodes.mf(nodes.decision(k+1)+(1:cfg.samplesPerChip:cfg.chipsPerBatch*cfg.samplesPerChip));
end
nodes.soft=syncrake_step('RakeTraffic',p);
nodes.decoded=[];
if decode,nodes.decoded=syncrake_step('Viterbi',syncrake_step('Deinterleave',nodes.soft));end
end
