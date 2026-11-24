function [iTable, composite] = race_tx_constellation(pilot, sync, traffic, sumFmt, sigFmt, pnFmt)
% Evaluate the canonical fixed-point transmitter at its four chip signs.
syncSigns = [-1; -1; 1; 1];
trafficSigns = [-1; 1; -1; 1];
pilotCodes = fx_value(repmat(pilot.q, 4, 1), pilot.fmt, pilot.bound);
syncCodes = fx_value(sync.q * syncSigns, sync.fmt, sync.bound);
trafficCodes = fx_value(traffic.q * trafficSigns, traffic.fmt, traffic.bound);
pair = fx_add(pilotCodes, syncCodes, sumFmt, 'tx.sum12');
chips = fx_add(pair, trafficCodes, sigFmt, 'tx.composite');
composite = double(chips);
iTable = double(fx_quant(fx_value([chips.q; -chips.q], sigFmt, chips.bound), pnFmt, 'tx.pnOut'));
end
