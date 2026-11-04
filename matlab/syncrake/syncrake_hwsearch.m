function [meta,metric] = syncrake_hwsearch(rx,cfg)
% Pilot-only coherent segments followed by noncoherent energy accumulation.
if isfield(cfg,'fixed') && cfg.fixed.Searcher
 [meta,metric]=fixed_search(rx,cfg); return
end
n=cfg.searcherNc*cfg.searcherM;
delays=(cfg.searchMinDelaySamples:cfg.searchMaxDelaySamples).';
metric=zeros(size(delays));
ref=conj(cfg.pn(1:n));
for k=1:numel(delays)
    segment=rx(delays(k)+(1:cfg.samplesPerChip:n*cfg.samplesPerChip));
    z=sum(reshape(segment(:).*ref,cfg.searcherNc,cfg.searcherM),1);
    metric(k)=sum(real(z).^2+imag(z).^2);
end
meta=syncrake_hwdecision(metric,cfg);
end
