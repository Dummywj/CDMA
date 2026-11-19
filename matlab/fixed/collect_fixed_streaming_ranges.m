function stats = collect_fixed_streaming_ranges(outDir,numBatches,ebnoGrid,caseNames)
%COLLECT_FIXED_STREAMING_RANGES Save R5 integer-bit tail statistics.
if nargin < 1 || isempty(outDir), outDir='ai_docs/archive/r2-fixed-hw/ranges'; end
if nargin < 2 || isempty(numBatches), numBatches=20; end
if nargin < 3 || isempty(ebnoGrid), ebnoGrid=[1.5 2 2.5 3]; end
if nargin < 4 || isempty(caseNames), caseNames='CD'; end
if ~isfolder(outDir), mkdir(outDir); end
addpath('matlab/syncrake'); addpath('matlab/fixed');
stats=struct();
for ci=1:numel(caseNames)
    caseName=caseNames(ci);
    for ei=1:numel(ebnoGrid)
        assignin('base','cfg',struct()); d=[2;7]; if ci==2, d(2)=7.5; end
        cfg=init_syncrake(struct('shaping',true,'searcherMode','hw', ...
            'streaming',true,'pathDelays',d,'EbNoDb',ebnoGrid(ei)));
        cfg.hw=fixed_hw_config(cfg).hw;
        rows=struct();
        for b=0:numBatches-1
            n=fixed_streaming_batch(cfg,b);
            groups=n.rangeGroups; names=fieldnames(groups);
            for k=1:numel(names)
                key=names{k}; v=groups.(key); if ~isfield(rows,key), rows.(key)=init_row(key,cfg.hw.groups); end
                rows.(key)=add_row(rows.(key),v);
            end
        end
        key=[caseName '_' strrep(num2str(ebnoGrid(ei)),'.','p')];
        [stats.(key),histogram]=final_rows(rows,cfg.hw.groups);
        table=stats.(key); %#ok<NASGU>
        save(fullfile(outDir,[key '.mat']),'caseName','ebnoGrid','numBatches','cfg','table','histogram');
        writetable(stats.(key),fullfile(outDir,[key '.csv']));
    end
end
end

function q=init_row(name,groups)
if isfield(groups,name), I=groups.(name).I; else, I=2; end
q=struct('name',name,'count',0,'maxAbs',0,'sum2',0,'I',I,'hist',zeros(1,numel(2.^(-8:1/16:10))-1),'exceed',zeros(1,5));
end
function q=add_row(q,v)
v=real([v(:);imag(v(:))]); a=abs(v); q.count=q.count+numel(v);
q.maxAbs=max(q.maxAbs,max(a)); q.sum2=q.sum2+sum(v.^2);
edges=2.^(-8:1/16:10); q.hist=q.hist+histcounts(a,edges);
for j=0:4, q.exceed(j+1)=q.exceed(j+1)+nnz(a>=2^(q.I-j-1)); end
end
function [t,histogram]=final_rows(rows,groups)
names=fieldnames(rows); out=cell(numel(names),12);
histogram=struct('edges',2.^(-8:1/16:10),'counts',struct());
for k=1:numel(names)
    q=rows.(names{k}); key=matlab.lang.makeValidName(q.name);
    if isfield(groups,key), I=groups.(key).I; F=groups.(key).F;
    else, I=max(2,ceil(log2(max(q.maxAbs,eps)))+2); F=0; end
    p=q.exceed/max(1,q.count);
    izero=floor(log2(max(q.maxAbs,eps)))+2;
    out(k,:)={q.name,q.count,q.maxAbs,sqrt(q.sum2/max(1,q.count)),I,F,izero,p(1),p(2),p(3),p(4),p(5)};
    histogram.counts.(key)=q.hist;
end
t=cell2table(out,'VariableNames',{'Group','Count','MaxAbs','Rms','IBase','F','IZeroMin', ...
    'P_ge_IBase','P_ge_IBase_m1','P_ge_IBase_m2','P_ge_IBase_m3','P_ge_IBase_m4'});
end
