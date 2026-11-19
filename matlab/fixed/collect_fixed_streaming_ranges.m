function stats = collect_fixed_streaming_ranges(outDir,numBatches,ebnoGrid,caseNames,widthConfig)
%COLLECT_FIXED_STREAMING_RANGES Save R5 tails, histograms and saturation logs.
if nargin < 1 || isempty(outDir), outDir='ai_docs/archive/r2-fixed-hw/ranges'; end
if nargin < 2 || isempty(numBatches), numBatches=20; end
if nargin < 3 || isempty(ebnoGrid), ebnoGrid=[1.5 2 2.5 3]; end
if nargin < 4 || isempty(caseNames), caseNames='CD'; end
if nargin < 5, widthConfig=struct(); end
if ~isfolder(outDir), mkdir(outDir); end
addpath('matlab/syncrake','matlab/fixed');
stats=struct();
edges=[0 2.^(-16:1/16:25) Inf];
complexGroups={'txFirOut','adcCode','mfOut','searchAcc','pilotH'};
for caseName=caseNames
    archive=load(fullfile('ai_docs','archive','r1-streaming-float',[caseName '-sweep.mat']));
    for ei=1:numel(ebnoGrid)
        cfg=archive.cfg;
        cfg.EbNoDb=ebnoGrid(ei);
        p=find(archive.ebnoGrid==cfg.EbNoDb,1);
        if isempty(p), p=ei; end
        cfg.noiseSeedOffset=archive.seedIndices(p)*100000;
        cfg.hw=widthConfig;
        cfg=fixed_hw_config(cfg);
        cfg.hw.collectSearchTrace=true;
        cfg.hw.collectPathMetrics=true;
        rows=struct();
        sat=table();
        for b=0:numBatches-1
            fx_log_reset;
            fx_debug('reset');
            n=fixed_streaming_batch(cfg,b);
            groups=n.rangeGroups; names=fieldnames(groups);
            for k=1:numel(names)
                name=names{k};
                if ~isfield(rows,name), rows.(name)=init_row(edges); end
                rows.(name)=add_row(rows.(name),groups.(name),edges,ismember(name,complexGroups));
            end
            sat=add_saturation(sat,n.saturationCounts);
        end
        key=[caseName '_' strrep(num2str(cfg.EbNoDb),'.','p')];
        [stats.(key),histogram,tails]=final_rows(rows,cfg.hw.groups,edges);
        payload=struct('caseName',caseName,'numBatches',numBatches,'cfg',cfg, ...
            'table',stats.(key),'histogram',histogram,'tails',tails,'sat',sat);
        save(fullfile(outDir,[key '.mat']),'-struct','payload');
        writetable(stats.(key),fullfile(outDir,[key '.csv']));
        writetable(tails,fullfile(outDir,[key '-tails.csv']));
        writetable(sat,fullfile(outDir,[key '-saturation.csv']));
    end
end
end

function q=init_row(edges)
q=struct('count',0,'maxAbs',0,'sum2',0,'hist',zeros(1,numel(edges)-1));
end

function q=add_row(q,v,edges,complexGroup)
if complexGroup
    v=[real(v(:));imag(v(:))];
end
a=abs(v(:));
q.count=q.count+numel(a);
q.maxAbs=max([q.maxAbs;max(a)]);
q.sum2=q.sum2+sum(a.^2);
q.hist=q.hist+histcounts(a,edges);
end

function [t,histogram,tails]=final_rows(rows,groups,edges)
names=fieldnames(rows);
out=cell(numel(names),12);
tailRows={};
histogram=struct('edges',edges,'counts',struct());
for k=1:numel(names)
    name=names{k};
    q=rows.(name);
    g=groups.(name);
    I=g.I;
    if q.maxAbs>0
        zeroI=floor(log2(q.maxAbs))+2;
    else
        zeroI=-Inf;
    end
    candidates=(I-4):max(I,zeroI);
    probabilities=zeros(size(candidates));
    for j=1:numel(candidates)
        threshold=2^(candidates(j)-1);
        if threshold<=q.maxAbs
            edge=find(edges==threshold,1);
            assert(~isempty(edge),'A tail threshold lies outside the histogram grid.');
            probabilities(j)=sum(q.hist(edge:end))/q.count;
        end
        tailRows(end+1,:)={name,candidates(j),threshold,probabilities(j)}; %#ok<AGROW>
    end
    p=probabilities(5:-1:1);
    out(k,:)={name,q.count,q.maxAbs,sqrt(q.sum2/max(1,q.count)),I,g.F,zeroI,p(1),p(2),p(3),p(4),p(5)};
    histogram.counts.(name)=q.hist;
end
t=cell2table(out,'VariableNames',{'Group','Count','MaxAbs','Rms','IBase','F','IZeroMin', ...
    'P_ge_IBase','P_ge_IBase_m1','P_ge_IBase_m2','P_ge_IBase_m3','P_ge_IBase_m4'});
tails=cell2table(tailRows,'VariableNames',{'Group','I','Threshold','Probability'});
end

function sat=add_saturation(sat,current)
if isempty(sat), sat=current; return; end
[exists,index]=ismember(current.Node,sat.Node);
prior=index(exists);
first=current.FirstOccurrence(exists)+sat.TotalSamples(prior);
newFirst=isnan(sat.FirstOccurrence(prior)) & ~isnan(first);
sat.FirstOccurrence(prior(newFirst))=first(newFirst);
sat.Count(prior)=sat.Count(prior)+current.Count(exists);
sat.TotalSamples(prior)=sat.TotalSamples(prior)+current.TotalSamples(exists);
sat=[sat;current(~exists,:)];
end
