function z=quantization_apply(a,c,o,stage)
% Replay only the changed stage and its downstream production stages.
c.fixed=struct();c.fx=struct();
names=fieldnames(o);for k=1:numel(names),c.(names{k})=o.(names{k});end
c=fixed_config(c);assignin('base','cfg',c);z=a;
if strcmp(stage,'tx') || strcmp(stage,'all')
 z=fixed_batch(c,a.batch);return
end
if ismember(stage,{'adc','mf'})
 z.mf=syncrake_step('MatchFilter',a.channel);
end
if ismember(stage,{'adc','mf','search'})
 [z.decision,z.metric]=syncrake_hwsearch(z.mf,c);
end
if ismember(stage,{'adc','mf','search','pilot'})
 p=syncrake_step('PilotEstimate',[z.mf;z.decision]);z.h=p(end-1:end);
end
if ~strcmp(stage,'soft')
 z.soft=syncrake_step('RakeTraffic',[z.mf;z.decision;z.h]);
else
 z.soft=syncrake_step('RakeTraffic',[a.mf;a.decision;a.h]);
end
z.decoded=syncrake_step('Viterbi',syncrake_step('Deinterleave',z.soft));
end
