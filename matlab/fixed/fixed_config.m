function cfg=fixed_config(cfg)
% Independent arithmetic switches and conservative exact-double formats.
stages={'Tx','TxFIR','ADC','MF','Searcher','PilotEstimate','RakeTraffic','Soft'};
if ~isfield(cfg,'fixed'), cfg.fixed=struct(); end
for k=1:numel(stages)
 if ~isfield(cfg.fixed,stages{k}), cfg.fixed.(stages{k})=false; end
 assert(islogical(cfg.fixed.(stages{k})) && isscalar(cfg.fixed.(stages{k})));
end
if ~isfield(cfg,'fx'), cfg.fx=struct(); end
names={'signal','coef','acc','energy','soft'};
formats={fx_fmt(38,22),fx_fmt(25,23),fx_fmt(50,22),fx_fmt(50,22),fx_fmt(38,22)};
for k=1:numel(names)
 if ~isfield(cfg.fx,names{k}), cfg.fx.(names{k})=formats{k}; end
end
end
