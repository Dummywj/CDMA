function y=fixed_stage(stage,u,cfg)
% Arithmetic library implementation; Viterbi stays in the production vitdec path.
F=cfg.fx;
if strcmp(stage,'ChannelSum')
 v=fx_node(reshape(u,[],3),fixed_fmt(cfg,'tx.amplitudes',F.signal),'tx.amplitudes');
 y=fx_add(fx_add(v(:,1),v(:,2),fixed_fmt(cfg,'tx.sum12',F.signal),'tx.sum12'),v(:,3),fixed_fmt(cfg,'tx.sum',F.signal),'tx.sum'); y=double(y);return
end
if strcmp(stage,'RakeTraffic') && ~cfg.fixed.RakeTraffic
 saved=cfg; cfg.fixed.Soft=false; assignin('base','cfg',cfg);
 cleanup=onCleanup(@() assignin('base','cfg',saved));
 y=syncrake_step('RakeTraffic',u);
 y=double(fx_node(y,fixed_fmt(cfg,'soft.out',F.soft),'soft.out'));
 return
end
rx=fx_node(u(1:cfg.rxSamples),fixed_fmt(cfg,'finger.input',F.signal),'finger.input');
meta=real(u(cfg.rxSamples+(1:6))); tau=round(meta(2:3));
if cfg.forceIntegerChipTiming
 tau=min(round(tau/cfg.samplesPerChip)*cfg.samplesPerChip,floor(cfg.searchMaxDelaySamples/cfg.samplesPerChip)*cfg.samplesPerChip);
end
pn=fx_node(conj(cfg.pn),fixed_fmt(cfg,'finger.pn',F.coef),'finger.pn');
if strcmp(stage,'PilotEstimate')
 h=zeros(2,1);
 for k=1:2
  seg=rx(tau(k)+(1:cfg.samplesPerChip:cfg.chipsPerBatch*cfg.samplesPerChip));
  p=fx_cmul(seg,pn,fixed_fmt(cfg,'pilot.product',F.signal),'pilot.product');
  a=fx_acc(p,fixed_fmt(cfg,'pilot.acc',F.acc),'pilot.acc',1,'fast');
  % First shift avoids multiplying a long accumulator by a fine coefficient.
  a=fx_shift(a,-16,fixed_fmt(cfg,'pilot.scaled',F.signal),'pilot.scaled');
  c=fx_node(2^16/(cfg.chipsPerBatch*cfg.pilotAmplitude),fixed_fmt(cfg,'pilot.coef',F.coef),'pilot.coef');
  h(k)=double(fx_mul(a,c,fixed_fmt(cfg,'pilot.h',F.signal),'pilot.h'));
 end
 y=[u;h]; return
end
 if meta(1)<0.5, y=zeros(1536,1); return; end
 h=fx_node(u(end-1:end),fixed_fmt(cfg,'rake.h',F.signal),'rake.h'); z=zeros(1536,2);
 for k=1:2
  seg=rx(tau(k)+(1:cfg.samplesPerChip:cfg.chipsPerBatch*cfg.samplesPerChip));
  p=fx_cmul(seg,pn,fixed_fmt(cfg,'rake.despread',F.signal),'rake.despread');
  w=fx_mul(reshape(p,64,[]),cfg.trafficWalsh,fixed_fmt(cfg,'rake.walsh',F.signal),'rake.walsh');
  a=fx_acc(w,fixed_fmt(cfg,'rake.acc',F.acc),'rake.acc',1,'fast');
  a=fx_shift(a,-6,fixed_fmt(cfg,'rake.average',F.signal),'rake.average');
  z(:,k)=double(fx_mul(a,fx_node(1/cfg.trafficAmplitude,fixed_fmt(cfg,'rake.amplitude',F.coef),'rake.amplitude'),fixed_fmt(cfg,'rake.symbol',F.signal),'rake.symbol')).';
 end
 zf=fixed_fmt(cfg,'rake.symbol',F.signal);z=fx_value(z*2^zf.F,zf);
 p=fx_cmul(z,conj(h.'),fixed_fmt(cfg,'rake.weighted',F.signal),'rake.weighted');
 y=real(fx_acc(p,fixed_fmt(cfg,'rake.combine',F.acc),'rake.combine',2,'fast'));
if cfg.fixed.Soft, y=double(fx_node(y,fixed_fmt(cfg,'soft.out',F.soft),'soft.out')); end
y=double(y);
end
