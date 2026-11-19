function [decoded, info] = vit_decode(soft, cfg)
%VIT_DECODE Independent frames in columns; positive samples mean bit zero.
% cfg: mode float/fixed, q, scale, shift, input soft/quantized,
% normalization minimum/modulo, metricWidth, branchWidth, depth.
% Quantized input uses unsigned confidence: 0 strongest zero, 2^q-1 one.
% Ties: lower predecessor, highest final/best state (MATLAB CPU convention).
if nargin < 2, cfg = struct(); end
cfg = defaults(cfg);
validateattributes(soft,{'double'},{'real','finite','2d','nonempty'});
if isrow(soft), soft = soft.'; end
[n,F] = size(soft); N = n/2;
assert(mod(n,2)==0 && cfg.depth<=N,'vit:Length','Invalid frame length.');
validateattributes(cfg.depth,{'double'},{'scalar','integer','positive'});
fixed = strcmp(cfg.mode,'fixed');
assert(fixed || strcmp(cfg.mode,'float'),'vit:Mode','Unknown mode.');
wrap = strcmp(cfg.normalization,'modulo');
assert(wrap || strcmp(cfg.normalization,'minimum'),'vit:Normalization','Unknown normalization.');
if fixed
    validateattributes(cfg.q,{'double'},{'scalar','integer','>=',2,'<=',13});
    validateattributes(cfg.scale,{'double'},{'scalar','positive','finite'});
    validateattributes(cfg.shift,{'double'},{'scalar','integer','>=',-52,'<=',52});
    assert(cfg.branchWidth>=cfg.q+1,'vit:BranchWidth','Branch width must be at least q+1.');
    validateattributes(cfg.metricWidth,{'double'},{'scalar','integer','>=',2,'<=',40});
    L = 2^cfg.q-1;
    sf = fx_fmt(cfg.q,0,'signed',false);
    bf = fx_fmt(cfg.branchWidth,0,'signed',false);
    mf = fx_fmt(cfg.metricWidth,0,'signed',false,'overflow','wrap');
    if ~wrap, mf.overflow = 'sat'; end
    if strcmp(cfg.input,'quantized')
        assert(all(soft(:)>=0 & soft(:)<=L & soft(:)==floor(soft(:))), ...
            'vit:Input','Quantized samples must be integers in [0,2^q-1].');
        z = fx_quant(soft,sf,'vit.soft');
    else
        assert(strcmp(cfg.input,'soft'),'vit:Input','Unknown input convention.');
        z = fx_quant(L/2-pow2(cfg.scale*soft,cfg.shift),sf,'vit.soft');
    end
    branch = zeros(4,N,F);
    a = reshape(z(1:2:end,:),1,N,F); b = reshape(z(2:2:end,:),1,N,F);
    ac = fx_sub(L,a,sf,'vit.complement'); bc = fx_sub(L,b,sf,'vit.complement');
    branch(1,:,:) = fx_add(a,b,bf,'vit.branch');
    branch(2,:,:) = fx_add(a,bc,bf,'vit.branch');
    branch(3,:,:) = fx_add(ac,b,bf,'vit.branch');
    branch(4,:,:) = fx_add(ac,bc,bf,'vit.branch');
else
    z = min(max(soft,-1e12),1e12);
    a = reshape(z(1:2:end,:),1,N,F); b = reshape(z(2:2:end,:),1,N,F);
    branch = cat(1,-a-b,-a+b,a-b,a+b);
end
tab = vit_trellis_tables();
pm = zeros(256,F); valid = false(256,1); valid(1)=true;
history = false(256,F,N); decoded = zeros(N,F); offsets = (0:F-1)*256;
ties = zeros(1,F); spread = 0;
maxMetric = 0;
% The reference trace keeps the original per-register fx operations.
fastPath = fixed && ~fx_strict() && ~fx_trace('enabled');
if fastPath
    pathLimit = 2^cfg.metricWidth;
    pathOver = false(2*256*F,N);
    normSamples = 0;
end
pathMetrics = [];
if fixed && cfg.collectPathMetrics
    pathMetrics = zeros(2*256*F*N,1);
end
pathCount = 0;
for k = 1:N
    bm = reshape(branch(:,k,:),4,F);
    a = pm(tab.pred(:,1),:); b = pm(tab.pred(:,2),:);
    ba = bm(tab.out(:,1),:); bb = bm(tab.out(:,2),:);
    va = valid(tab.pred(:,1)); vb = valid(tab.pred(:,2));
    if ~isempty(pathMetrics)
        candidates = reshape([a(va,:)+ba(va,:); b(vb,:)+bb(vb,:)],[],1);
        pathMetrics(pathCount+(1:numel(candidates))) = candidates;
        pathCount = pathCount+numel(candidates);
    end
    if fastPath
        % Sum of integer operands below 2^40 is exactly represented.
        a = a+ba;
        b = b+bb;
        pathOver(:,k) = [a(:)>=pathLimit; b(:)>=pathLimit];
        if wrap
            a = mod(a,pathLimit);
            b = mod(b,pathLimit);
        else
            a = min(a,pathLimit-1);
            b = min(b,pathLimit-1);
        end
    elseif fixed
        a = fx_quant(a+ba,mf,'vit.path'); b = fx_quant(b+bb,mf,'vit.path');
    else
        a = a+ba; b = b+bb;
    end
    if fixed && wrap
        delta = mod(b-a+2^(cfg.metricWidth-1),2^cfg.metricWidth)-2^(cfg.metricWidth-1);
        pick = delta<0;
    else
        pick = b<a;
    end
    pick = (pick & vb) | (~va & vb);
    ties = ties+sum(a==b & va & vb,1);
    pm = a; pm(pick)=b(pick); valid = va|vb;
    history(:,:,k)=pick;
    if fixed && wrap
        % All reachable metrics fit in an arc shorter than half the modulus
        % when 2^(W-1)>18*(2^q-1); compare relative to one reachable state.
        anchor = find(valid,1);
        rank = mod(pm-pm(anchor,:)+2^(cfg.metricWidth-1),2^cfg.metricWidth)-2^(cfg.metricWidth-1);
    else
        rank = pm;
    end
    maxMetric = max(maxMetric,max(abs(rank),[],'all'));
    rank(~valid,:)=inf;
    low = min(rank,[],1);
    [~,rev] = min(flipud(rank),[],1); best = 257-rev;
    spread = max(spread,max(max(rank(valid,:),[],1)-low));
    if ~wrap
        pm(~valid,:)=0;
        if fastPath
            % Subtracting the minimum preserves the unsigned register range.
            pm(valid,:) = pm(valid,:)-low;
            normSamples = normSamples + nnz(valid)*F;
        elseif fixed
            pm(valid,:) = fx_quant(pm(valid,:)-low,mf,'vit.normalize');
        else
            pm(valid,:) = pm(valid,:)-low;
        end
    end
    if k>cfg.depth
        state = best;
        for j = k:-1:k-cfg.depth+1
            ix = state+offsets;
            h = history(:,:,j);
            state = reshape(tab.pred(state,1),1,[])+double(h(ix));
        end
        decoded(k-cfg.depth,:) = state>128;
    end
end
if fastPath
    fx_log('record','vit.path',pathOver);
    if ~wrap, fx_log('zero','vit.normalize',normSamples); end
end
state=best;
for j=N:-1:N-cfg.depth+1
    decoded(j,:) = state>128;
    ix=state+offsets; h=history(:,:,j);
    state=reshape(tab.pred(state,1),1,[])+double(h(ix));
end
info = struct('acsTies',ties,'maxSpread',spread,'maxPathMetric',maxMetric,'pathMetrics',pathMetrics(1:pathCount),'config',cfg);
end

function cfg = defaults(cfg)
d = struct('mode','float','q',4,'scale',2,'shift',0,'input','soft', ...
    'normalization','minimum','metricWidth',10,'branchWidth',[], 'depth',40,'collectPathMetrics',false);
names = fieldnames(d);
for k=1:numel(names)
    if ~isfield(cfg,names{k}), cfg.(names{k})=d.(names{k}); end
end
if isempty(cfg.branchWidth), cfg.branchWidth=cfg.q+1; end
end
