function nodes = fixed_streaming_batch(cfg,batch,decode,adcBypass,reference,changedGroup)
%FIXED_STREAMING_BATCH Hardware-friendly fixed-point R1 streaming link.
% The channel and AWGN remain floating-point test fixtures. Every modeled
% transmitter, ADC, receiver, detector, combiner, and decoder boundary is
% quantized on an explicit integer grid.
if nargin < 3, decode = true; end
if nargin < 4, adcBypass = false; end
if nargin < 5, reference=[]; end
if nargin < 6, changedGroup=''; end
cfg = fixed_hw_prepare(cfg);
assignin('base','cfg',cfg);
if ~isempty(reference)
    if strcmp(changedGroup,'mfOut')
        mfAll=fixed_hw_fir(reference.adc,cfg,'mf');
        reference.mf=mfAll(cfg.matchFilterGroupDelay+1:end);
    end
    nodes=receive(reference,cfg,decode,changedGroup);
    return
end
g = cfg.hw.groups;
osr = cfg.samplesPerChip;
prefixChips = cfg.streamingPrefixChips;
searchChips = cfg.searcherNc*cfg.searcherM;
searchStartChip = cfg.agcWarmupChips;
searchEndChip = searchStartChip + searchChips;

sync = syncrake_step('SyncWalsh',syncrake_step('SyncRepeatInterleave', ...
    syncrake_step('SyncEncode',syncrake_step('SyncSource',0))));
sync = repmat(sync,ceil(prefixChips/numel(sync)),1);
sync = sync(1:prefixChips);
prefixSymbols = cfg.pilotAmplitude + sync;
prefixSymbols(1:searchEndChip) = cfg.pilotAmplitude;
bits = syncrake_step('TrafficSource',batch*cfg.batchSeconds);
traffic = syncrake_step('TrafficWalsh',syncrake_step('Interleave', ...
    syncrake_step('ConvEncode',bits)));
batchSymbols = cfg.pilotAmplitude + sync(1:cfg.chipsPerBatch) + traffic;
symbols = [prefixSymbols(:);batchSymbols(:)];

% PN is QPSK with components +/-1/sqrt(2). Keep only the two sign bits in
% the chip path. The common 1/sqrt(2)*txScale factor is in tx.fir.coef.
sumfx = fx_node(symbols,g.txSum,'tx.sum');
pnPrefix = cfg.pn(mod((0:prefixChips-1)',numel(cfg.pn))+1);
pnBatch = cfg.pn(mod((0:cfg.chipsPerBatch-1)',numel(cfg.pn))+1);
pnFull = [pnPrefix; pnBatch];
pnSign = complex(sign(real(pnFull)),sign(imag(pnFull)));
chipq = complex(sumfx.q.*real(pnSign),sumfx.q.*imag(pnSign));
txChips = double(fx_value(chipq,g.txSum));
stuffed = zeros(numel(txChips)*osr + cfg.matchFilterGroupDelay,1);
stuffed(1:osr:numel(txChips)*osr) = txChips;
tx = fixed_hw_fir(stuffed,cfg,'tx.fir',osr);

maxDelay = cfg.searchMaxDelaySamples;
channel = zeros(numel(tx)+maxDelay,1);
for k=1:numel(cfg.pathDelaySamples)
    idx=(1:numel(tx))+cfg.pathDelaySamples(k);
    channel(idx)=channel(idx)+cfg.pathGains(k)*tx;
end
variance=(cfg.trafficAmplitude*cfg.txScale)^2*cfg.chipRate/ ...
    (cfg.payloadPerFrame*cfg.framesPerBatch/cfg.batchSeconds)/10^(cfg.EbNoDb/10);
if cfg.noiseEnabled
    stream=RandStream('mt19937ar','Seed',cfg.seed+100000+cfg.noiseSeedOffset+batch);
    channel=channel+sqrt(variance/2)*complex(randn(stream,numel(channel),1), ...
        randn(stream,numel(channel),1));
end
[adc,agc]=fixed_streaming_agc(channel,cfg);
if adcBypass
    % Diagnostic reference with the same VGA command and MF coefficients.
    analog=10.^(agc.gainDb/20).*channel;
    mfAll=fx_quant(filter(double(cfg.hw.mfCoefficients),1,analog),g.mfOut,'mf.out');
else
    mfAll=fixed_hw_fir(adc,cfg,'mf');
end
mf=mfAll(cfg.matchFilterGroupDelay+1:end);

nodes=struct('bits',bits,'txSum',double(sumfx),'txChips',txChips,'txChipsQ',chipq,'txFIR',tx, ...
    'txFirCoefficients',double(cfg.hw.txFirCoefficients),'channel',channel, ...
    'vgaGainCommand',agc.gainCommand,'adcCodes',agc.adcCodes,'adc',adc, ...
    'agc',agc,'mf',mf,'txEnergy',mean(abs(cfg.txScale*batchSymbols(:).*cfg.pn).^2), ...
    'trafficEnergy',mean(abs(cfg.txScale*traffic(:).*cfg.pn).^2), ...
    'compositeEnergy',mean(abs(cfg.txScale*batchSymbols(:).*cfg.pn).^2), ...
    'prefixChips',prefixChips);
nodes=receive(nodes,cfg,decode,'');
end

function nodes=receive(nodes,cfg,decode,changedGroup)
% An isolation replay can reuse upstream stages whose format is unchanged.
g=cfg.hw.groups;
mf=nodes.mf;
osr=cfg.samplesPerChip;
searchChips=cfg.searcherNc*cfg.searcherM;
searchStartChip=cfg.agcWarmupChips;
searchEndChip=searchStartChip+searchChips;
searchInput=mf(searchStartChip*osr+1:searchStartChip*osr+searchChips*osr+cfg.searchMaxDelaySamples);
searchCfg=cfg; searchCfg.searcherPnOffset=searchStartChip;
if ismember(changedGroup,{'pilotH','rakeCombine','soft'})
    meta=nodes.decision;
    metric=nodes.metric;
    searchTrace=struct('coherent',nodes.rangeGroups.searchAcc);
else
    [meta,metric,searchTrace]=syncrake_hwsearch(searchInput,searchCfg);
end
tau=round(real(meta(2:3)));
if cfg.forceIntegerChipTiming
    tau=round(tau/osr)*osr;
    tau=min(tau,floor(cfg.searchMaxDelaySamples/osr)*osr);
end
meta(2:3)=tau;

% One-shot pilot estimate from the last 65536 chips of pilot-only Searcher
% window, using a constant reciprocal coefficient outside the sample loop.
window=cfg.hw.pilotWindow;
endChip=searchEndChip;
pnIndex=mod((endChip-window:endChip-1)',numel(cfg.pn))+1;
h=zeros(2,1);
if ismember(changedGroup,{'rakeCombine','soft'})
    h=nodes.h;
else
    for k=1:2
        first=endChip*osr-window*osr+tau(k)+1;
        seg=mf(first:osr:first+(window-1)*osr);
        p=fx_cmul(fx_node(seg,g.mfOut,['pilot.input' num2str(k)]), ...
            fx_node(conj(cfg.pn(pnIndex)),fx_fmt(11,10),'pilot.pn'), ...
            g.mfOut,['pilot.product' num2str(k)]);
        accFmt=cfg.hw.internalWidths.pilotAccumulator;
        a=fx_acc(p,fx_fmt(accFmt.W,accFmt.F),'pilot.acc',1,'fast');
        pilotCoef=fx_node(1/(window*cfg.pilotAmplitude),fx_fmt(24,22),'pilot.coef');
        h(k)=double(fx_mul(a,pilotCoef,g.pilotH,['pilot.h' num2str(k)]));
    end
end

if meta(1)<0.5 || ~any(h)
    soft=zeros(1536,1);
    rake=struct('normalised',soft,'denInt',uint64(0),'invQ',0);
else
    [soft,rake]=fixed_hw_rake(mf,meta,h,cfg);
end
decoded=[];
vitInfo=struct('maxPathMetric',0,'pathMetrics',[]);
data=reshape(soft,384,4); restored=zeros(size(data));
restored(cfg.trafficPermutation,:)=data;
deinterleaved=restored(:);
if decode
    [decoded,vitInfo]=vit_decode(reshape(deinterleaved,384,4),cfg.viterbi);
    decoded=decoded(:);
end

nodes.decision=meta;
nodes.metric=metric;
nodes.h=h;
nodes.rakeSoft=soft;
nodes.rakeDenInt=rake.denInt;
nodes.rakeInvQ=rake.invQ;
nodes.soft=soft;
nodes.deinterleavedSoft=deinterleaved;
nodes.decoded=decoded;
nodes.errors=ternary_errors(decoded,nodes.bits,decode);
nodes.saturationCounts=fx_report();
nodes.rangeGroups=struct('txSum',nodes.txSum,'txFirOut',nodes.txFIR, ...
    'adcCode',nodes.adcCodes,'mfOut',mf,'searchAcc',searchTrace.coherent, ...
    'searchEnergy',metric*2^-22,'pilotH',h,'rakeCombine',rake.normalised, ...
    'soft',soft,'vitReliability',floor((2^cfg.viterbi.q-1)/2-cfg.viterbi.scale*soft+0.5), ...
    'vitPathMetric',vitInfo.pathMetrics);
if isempty(vitInfo.pathMetrics), nodes.rangeGroups.vitPathMetric=vitInfo.maxPathMetric; end
end

function e = ternary_errors(decoded,bits,decode)
if decode, e=nnz(decoded~=bits); else, e=NaN; end
end

function cfg=fixed_hw_prepare(cfg)
cfg=fixed_hw_config(cfg);
if ~isfield(cfg,'fixed'), cfg.fixed=struct(); end
for name={'Tx','TxFIR','ADC','MF','Searcher','PilotEstimate','RakeTraffic','Soft'}
    cfg.fixed.(name{1})=true;
end
% Reuse existing arithmetic kernels for Searcher/control paths with hardware
% group formats. The FIR path uses fixed_hw_fir above.
cfg.fx.signal=cfg.hw.groups.mfOut;
cfg.fx.coef=fx_fmt(11,10);
cfg.fx.acc=cfg.hw.groups.searchAcc;
cfg.fx.energy=cfg.hw.groups.searchEnergy;
cfg.fx.soft=cfg.hw.groups.soft;
q=cfg.hw.groups.vitReliability.W;
cfg.viterbi=struct('mode','fixed','q',q,'scale',cfg.hw.viterbiScale,'shift',0, ...
    'input','soft','normalization','minimum','metricWidth',cfg.hw.groups.vitPathMetric.W, ...
    'branchWidth',q+1,'depth',40);
if isfield(cfg.hw,'collectPathMetrics')
    cfg.viterbi.collectPathMetrics=cfg.hw.collectPathMetrics;
end
if cfg.hw.strict, fx_strict(true); else, fx_strict(false); end
end
