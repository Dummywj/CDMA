function out = collect_fixed_streaming_saturation(outDir,numBatches,ebnoGrid,caseNames)
%COLLECT_FIXED_STREAMING_SATURATION Aggregate per-node saturation logs.
if nargin<1 || isempty(outDir), outDir='ai_docs/archive/r2-fixed-hw/saturation100'; end
if nargin<2 || isempty(numBatches), numBatches=100; end
if nargin<3 || isempty(ebnoGrid), ebnoGrid=1.5:0.25:3; end
if nargin<4 || isempty(caseNames), caseNames='CD'; end
if ~isfolder(outDir), mkdir(outDir); end
out=struct();
for ci=1:numel(caseNames)
    caseName=caseNames(ci); rows=table();
    for ei=1:numel(ebnoGrid)
        d=[2;7]; if caseName=='D', d(2)=7.5; end
        assignin('base','cfg',struct()); cfg=init_syncrake(struct('shaping',true,'searcherMode','hw', ...
            'streaming',true,'pathDelays',d,'EbNoDb',ebnoGrid(ei),'noiseSeedOffset',ei*100000));
        cfg.hw=fixed_hw_config(cfg).hw; agg=table();
        for b=0:numBatches-1
            fx_log_reset; fx_debug('reset'); fx_trace('stop'); fixed_streaming_batch(cfg,b); q=fx_report();
            if isempty(agg), agg=q; agg.Count(:)=0; agg.TotalSamples(:)=0; agg.FirstOccurrence(:)=NaN; end
            names=agg.Node; for k=1:height(q)
                j=find(names==q.Node(k),1); if isempty(j), agg=[agg;q(k,:)]; else
                    agg.Count(j)=agg.Count(j)+q.Count(k); agg.TotalSamples(j)=agg.TotalSamples(j)+q.TotalSamples(k);
                    if isnan(agg.FirstOccurrence(j)) && ~isnan(q.FirstOccurrence(k)), agg.FirstOccurrence(j)=q.FirstOccurrence(k); end
                end
            end
        end
        agg.Case=repmat(string(caseName),height(agg),1); agg.EbNo_dB=repmat(ebnoGrid(ei),height(agg),1);
        rows=[rows;agg]; %#ok<AGROW>
    end
    out.(caseName)=rows; writetable(rows,fullfile(outDir,[caseName '-saturation.csv']));
end
save(fullfile(outDir,'saturation.mat'),'out','-v7');
end
