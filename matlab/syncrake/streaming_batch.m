function nodes = streaming_batch(cfg,batch)
% Process one prefix plus one traffic batch with causal receiver state.
if isfield(cfg,'fixedHw') && cfg.fixedHw
    nodes=fixed_streaming_batch(cfg,batch);
    return
end
assignin('base','cfg',cfg);
osr = cfg.samplesPerChip;
prefixChips = cfg.streamingPrefixChips;
prefixSamples = prefixChips*osr;
sync = syncrake_step('SyncWalsh', ...
    syncrake_step('SyncRepeatInterleave', ...
    syncrake_step('SyncEncode',syncrake_step('SyncSource',0))));
sync = repmat(sync,ceil(prefixChips/numel(sync)),1);
sync = sync(1:prefixChips);
% Keep the Searcher observation window pilot-clean. Sync is already running
% in the warm-up tail, where it cannot bias the acquisition metric.
searchChips = cfg.searcherNc*cfg.searcherM;
searchStartChip = cfg.agcWarmupChips;
searchEndChip = searchStartChip + searchChips;
prefixSymbols = cfg.pilotAmplitude + sync;
prefixSymbols(1:searchEndChip) = cfg.pilotAmplitude;
prefixChipsWave = cfg.txScale*prefixSymbols(:).*cfg.pn(mod((0:prefixChips-1)',numel(cfg.pn))+1);
bits = syncrake_step('TrafficSource',batch*cfg.batchSeconds);
traffic = syncrake_step('TrafficWalsh', ...
    syncrake_step('Interleave',syncrake_step('ConvEncode',bits)));
batchSymbols = cfg.pilotAmplitude + sync(1:cfg.chipsPerBatch) + traffic;
batchChips = cfg.txScale*batchSymbols(:).*cfg.pn;
chips = [prefixChipsWave; batchChips];

% Causal transmit shaping, channel, noise and ADC/VGA path.
stuffed = zeros(numel(chips)*osr + cfg.matchFilterGroupDelay,1);
stuffed(1:osr:numel(chips)*osr) = chips;
if cfg.fixed.TxFIR
    tx = fixed_fir(stuffed,cfg,'tx.fir');
else
    tx = filter(cfg.matchFilterTaps(:),1,stuffed);
end
maxDelay = cfg.searchMaxDelaySamples;
channel = zeros(numel(tx)+maxDelay,1);
for k = 1:numel(cfg.pathDelaySamples)
    idx = (1:numel(tx)) + cfg.pathDelaySamples(k);
    channel(idx) = channel(idx) + cfg.pathGains(k)*tx;
end
variance = (cfg.trafficAmplitude*cfg.txScale)^2 * cfg.chipRate / ...
    (cfg.payloadPerFrame*cfg.framesPerBatch/cfg.batchSeconds) / ...
    10^(cfg.EbNoDb/10);
if cfg.noiseEnabled
    stream = RandStream('mt19937ar', ...
        'Seed',cfg.seed + 100000 + cfg.noiseSeedOffset + batch);
    channel = channel + sqrt(variance/2)*complex( ...
        randn(stream,numel(channel),1),randn(stream,numel(channel),1));
end
[adc,state] = streaming_agc(channel,cfg);
if cfg.fixed.MF
    mfFiltered = fixed_fir(adc,cfg,'mf');
else
    mfFiltered = filter(cfg.matchFilterTaps(:),1,adc);
end
mf = mfFiltered(cfg.matchFilterGroupDelay+1:end);

% Acquisition consumes only the prefix samples.
searchInput = mf(searchStartChip*osr+1:searchStartChip*osr+searchChips*osr+cfg.searchMaxDelaySamples);
searchCfg = cfg;
searchCfg.searcherPnOffset = searchStartChip;
[meta,metric] = syncrake_hwsearch(searchInput,searchCfg);
tau = round(real(meta(2:3)));
if cfg.forceIntegerChipTiming
    tau = round(tau/osr)*osr;
    tau = min(tau,floor(cfg.searchMaxDelaySamples/osr)*osr);
end
window = cfg.pilotEstimatorWindow;
if strcmp(cfg.pilotEstimatorRegion,'pilot')
    estimateEndChip = searchEndChip;
else
    estimateEndChip = prefixChips;
end
pnIndex = mod((estimateEndChip-window:estimateEndChip-1)',numel(cfg.pn))+1;
ref = cfg.pilotAmplitude*cfg.pn(pnIndex);
h = zeros(2,1);
for k = 1:2
    first = estimateEndChip*osr-window*osr+tau(k)+1;
    segment = mf(first:osr:first+(window-1)*osr);
    h(k) = sum(segment.*conj(ref))/sum(abs(ref).^2);
end
if isfield(cfg,'hMode') && strcmp(cfg.hMode,'ideal')
    ref = cfg.pilotAmplitude*cfg.pn;
    for k = 1:2
        first = prefixSamples+tau(k)+1;
        segment = mf(first:osr:first+(cfg.chipsPerBatch-1)*osr);
        h(k) = sum(segment.*conj(ref))/sum(abs(ref).^2);
    end
end

% Rake reads the traffic interval after acquisition.  No traffic samples are
% retained for Searcher or channel estimation.
z = zeros(1536,2);
for k = 1:2
    first = prefixSamples+tau(k)+1;
    segment = mf(first:osr:first+(cfg.chipsPerBatch-1)*osr);
    despread = segment.*conj(cfg.pn);
    z(:,k) = (cfg.trafficWalsh.'*reshape(despread,64,[])).' / ...
        (64*cfg.trafficAmplitude);
end
if meta(1) < 0.5 || sum(abs(h).^2) < eps
    soft = zeros(1536,1);
else
    soft = real((z*conj(h(:)))/sum(abs(h).^2));
end
decoded = syncrake_step('Viterbi',syncrake_step('Deinterleave',soft));
nodes = struct('bits',bits,'txChips',chips,'txFIR',tx,'channel',channel, ...
    'adc',adc,'agc',state,'mf',mf,'decision',meta,'metric',metric, ...
    'h',h,'soft',soft,'decoded',decoded, ...
    'errors',nnz(decoded~=bits),'txEnergy',mean(abs(batchChips).^2), ...
    'trafficEnergy',mean(abs(cfg.txScale*traffic(:).*cfg.pn).^2), ...
    'compositeEnergy',mean(abs(batchChips).^2), ...
    'prefixChips',prefixChips);
end
