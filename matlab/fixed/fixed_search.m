function [meta,metric,trace]=fixed_search(rx,cfg)
% Scale the coherent sum before squaring to keep exact products below 2^53.
n=cfg.searcherNc*cfg.searcherM;
delays=(cfg.searchMinDelaySamples:cfg.searchMaxDelaySamples).';
offset=0;
if isfield(cfg,'searcherPnOffset'), offset=cfg.searcherPnOffset; end
ref=fx_node(conj(cfg.pn(mod(offset+(0:n-1)',numel(cfg.pn))+1)), ...
    fixed_fmt(cfg,'search.pn',cfg.fx.coef),'search.pn');
rx=fx_node(rx,fixed_fmt(cfg,'search.input',cfg.fx.signal),'search.input'); metric=zeros(size(delays));
coherent=[]; energyTrace=[];
for k=1:numel(delays)
 segment=rx(delays(k)+(1:cfg.samplesPerChip:n*cfg.samplesPerChip));
 p=fx_cmul(segment(:),ref,fixed_fmt(cfg,'search.product',cfg.fx.signal),'search.product');
 z=fx_acc(reshape(p,cfg.searcherNc,cfg.searcherM),fixed_fmt(cfg,'search.coherent',cfg.fx.acc),'search.coherent',1,'fast');
 coherent=[coherent; double(z(:))]; %#ok<AGROW>
 z=fx_shift(z,-11,fixed_fmt(cfg,'search.scaled',cfg.fx.signal),'search.scaled');
 energy=fx_abs2(z,fixed_fmt(cfg,'search.square',cfg.fx.energy),'search.square');
 energyTrace=[energyTrace; double(energy(:))]; %#ok<AGROW>
 metric(k)=double(fx_acc(energy,fixed_fmt(cfg,'search.energy',cfg.fx.energy),'search.energy',2,'fast'));
end
meta=syncrake_hwdecision(metric,cfg);
metric=metric*2^22;
trace=struct('coherent',coherent,'energy',energyTrace);
end
