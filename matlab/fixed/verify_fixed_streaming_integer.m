function report = verify_fixed_streaming_integer(cfg,batch)
%VERIFY_FIXED_STREAMING_INTEGER Strict-grid smoke check for one streaming batch.
if nargin < 1 || isempty(cfg)
    addpath('matlab/syncrake');
    assignin('base','cfg',struct());
    cfg=init_syncrake(struct('shaping',true,'searcherMode','hw', ...
        'streaming',true,'EbNoDb',2));
end
if nargin < 2, batch=0; end
cfg.hw=fixed_hw_config(cfg).hw;
cfg.hw.strict=true;
n=fixed_streaming_batch(cfg,batch);
g=cfg.hw.groups;
checks={n.txChips,g.txSum.F;n.txFIR,g.txFirOut.F;n.adcCodes,g.adcCode.F; ...
    n.mf,g.mfOut.F;n.h,g.pilotH.F;n.soft,g.soft.F; ...
    n.rangeGroups.vitReliability,0};
rows=cell(size(checks,1),3);
for k=1:size(checks,1)
    v=checks{k,1}; F=checks{k,2}; q=complex(real(v)*2^F,imag(v)*2^F);
    err=max(abs(q-round(q)),[],'all');
    rows(k,:)={k,F,err}; assert(err==0,'Non-integer fixed node at row %d',k);
end
report=cell2table(rows,'VariableNames',{'NodeIndex','FractionalBits','MaxGridError'});
fx_strict(false);
end
