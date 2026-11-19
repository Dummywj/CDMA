function [meta,metric,trace] = fixed_search(rx,cfg)
% Search independent delays in tiles using the same per-segment arithmetic.
nc = cfg.searcherNc;
segments = cfg.searcherM;
n = nc*segments;
delays = (cfg.searchMinDelaySamples:cfg.searchMaxDelaySamples).';
offset = 0;
if isfield(cfg,'searcherPnOffset'), offset = cfg.searcherPnOffset; end
ref = fx_node(conj(cfg.pn(mod(offset+(0:n-1)',numel(cfg.pn))+1)), ...
    fixed_fmt(cfg,'search.pn',cfg.fx.coef),'search.pn');
rx = fx_node(rx,fixed_fmt(cfg,'search.input',cfg.fx.signal),'search.input');
productFmt = fixed_fmt(cfg,'search.product',cfg.fx.signal);
coherentFmt = fixed_fmt(cfg,'search.coherent',cfg.fx.acc);
scaledFmt = fixed_fmt(cfg,'search.scaled',cfg.fx.signal);
squareFmt = fixed_fmt(cfg,'search.square',cfg.fx.energy);
energyFmt = fixed_fmt(cfg,'search.energy',cfg.fx.energy);
collectTrace = nargout>=3 && (~isfield(cfg,'hw') || ...
    ~isfield(cfg.hw,'collectSearchTrace') || cfg.hw.collectSearchTrace);
if isfield(cfg,'hw') && isfield(cfg.hw,'reviewNativeSearch') && cfg.hw.reviewNativeSearch ...
        && ~fx_strict() && ~fx_trace('enabled') && ~collectTrace && ...
        exist('r2_search_kernel','file')==3 && ...
        (~isfield(cfg.fx,'nodes') || isempty(fieldnames(cfg.fx.nodes))) && ...
        ~isempty(delays) && delays(1)>=0 && delays(end)+1+(n-1)*cfg.samplesPerChip<=numel(rx.q) && ...
        ~isreal(rx.q) && ~isreal(ref.q) && ...
        native_supports(productFmt,coherentFmt,energyFmt,ref.fmt)
    params = [nc,segments,cfg.samplesPerChip,productFmt.W,productFmt.F, ...
        coherentFmt.W,coherentFmt.F,energyFmt.W,energyFmt.F];
    [q,overflow] = r2_search_kernel(rx.q,ref.q,delays,params,ref.fmt.F);
    if overflow==0
        metric = q*2^-energyFmt.F;
        meta = syncrake_hwdecision(metric,cfg);
        metric = metric*2^22;
        trace = struct('coherent',[],'energy',[]);
        return
    end
end
metric = zeros(size(delays));
coherent = []; energyTrace = [];
if collectTrace
    coherent = complex(zeros(segments,numel(delays)));
    energyTrace = zeros(segments,numel(delays));
end
sampleIndices = (1:cfg.samplesPerChip:n*cfg.samplesPerChip).';
for first = 1:8:numel(delays)
    cols = first:min(first+7,numel(delays));
    segment = rx(sampleIndices+delays(cols).');
    p = fx_cmul(segment,ref,productFmt,'search.product');
    if coherentFmt.F<productFmt.F && strcmp(coherentFmt.round,'round') && ~fx_strict()
        % Half-up rounding commutes with adding a prior integer accumulator.
        % Keep a guard bit so the translated input never saturates.
        aligned = fx_fmt(productFmt.W-productFmt.F+coherentFmt.F+1, ...
            coherentFmt.F,'signed',productFmt.signed);
        p = fx_quant(p,aligned,'search.productAlign');
    end
    z = fx_acc(reshape(p,nc,segments,numel(cols)),coherentFmt,'search.coherent',1,'fast');
    if collectTrace, coherent(:,cols) = reshape(double(z),segments,[]); end
    % Scale the coherent sum before squaring to keep products below 2^53.
    z = fx_shift(z,-11,scaledFmt,'search.scaled');
    energy = fx_abs2(z,squareFmt,'search.square');
    if collectTrace, energyTrace(:,cols) = reshape(double(energy),segments,[]); end
    metric(cols) = reshape(double(fx_acc(energy,energyFmt,'search.energy',2,'fast')),[],1);
end
meta = syncrake_hwdecision(metric,cfg);
metric = metric*2^22;
trace = struct('coherent',coherent(:),'energy',energyTrace(:));
end

function valid = native_supports(mf,acc,energy,pn)
valid = mf.signed && acc.signed && energy.signed && ...
    all(strcmp({mf.round,acc.round,energy.round},'round')) && ...
    all(strcmp({mf.overflow,acc.overflow,energy.overflow},'sat')) && ...
    mf.W<=22 && mf.F>=8 && mf.F<=16 && ...
    acc.W<=34 && acc.F<=16 && energy.W<=48 && energy.F<=20 && pn.W<=11;
end
