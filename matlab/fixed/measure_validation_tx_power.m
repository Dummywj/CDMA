function measure_validation_tx_power(out, batches, levels)
% Measure float and candidate Tx FIR energy on the matched validation batches.
addpath('matlab/syncrake');
assignin('base','cfg',struct());
reference=init_syncrake(struct('shaping',true,'streaming',false,'searcherMode','hw'));
settings=fixed_quant_config('selected',levels);
candidate=reference;
candidate.fixed=settings.fixed;
candidate.fx=settings.fx;
candidate=fixed_config(candidate);
rows=zeros(batches,3);
for b=0:batches-1
 assignin('base','cfg',reference);
 bits=syncrake_step('TrafficSource',b*reference.batchSeconds);
 traffic=syncrake_step('TrafficWalsh',syncrake_step('Interleave',syncrake_step('ConvEncode',bits)));
 syncBits=syncrake_step('SyncRepeatInterleave',syncrake_step('SyncEncode',syncrake_step('SyncSource',0)));
 referenceTx=transmit(traffic,syncBits,reference);
 candidateTx=transmit(traffic,syncBits,candidate);
 rows(b+1,:)=[b sum(abs(referenceTx).^2) sum(abs(candidateTx).^2)];
end
energy=array2table(rows,'VariableNames',{'Batch','FloatEnergy','FixedEnergy'});
writetable(energy,out);
gain=10*log10(sum(energy.FixedEnergy)/sum(energy.FloatEnergy));
fprintf('Measured Tx energy on %d paired batches, %d samples each. Fixed/float gain %.9f dB.\n', ...
 batches,reference.txSamples,gain);
end

function y=transmit(traffic,syncBits,cfg)
assignin('base','cfg',cfg);
sync=syncrake_step('SyncWalsh',syncBits);
pilot=syncrake_step('PilotWalsh',cfg.pilotAmplitude);
summed=syncrake_step('ChannelSum',[traffic;sync;pilot]);
y=syncrake_step('IQSpread',summed);
end
