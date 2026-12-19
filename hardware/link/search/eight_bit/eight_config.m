function cfg=eight_config(opts)
t=jsondecode(fileread(opts.widthTable));
x=struct('agcMode',0,'pilotGroup',0,'rakeGroup',0,'partialF',4, ...
    'convergent',0,'reverse',0,'nc',1024,'segments',0);
if isfield(t,'experiment')
    names=fieldnames(t.experiment);
    for k=1:numel(names)
        key=names{k};
        assert(isfield(x,key));
        x.(key)=t.experiment.(key);
    end
end
opts.searcherNc=x.nc;
opts.searcherM=24576/x.nc;
if x.segments, opts.searcherM=x.segments; end
cfg=link_fx_config(opts);
cfg.exp=x;
cfg.detectorScale=1+15*(x.agcMode~=0);
end
