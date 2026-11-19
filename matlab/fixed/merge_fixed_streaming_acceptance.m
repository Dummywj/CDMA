function out = merge_fixed_streaming_acceptance(outDir,seed)
%MERGE_FIXED_STREAMING_ACCEPTANCE Merge per-point 1000-batch jobs.
if nargin < 1 || isempty(outDir), outDir='ai_docs/archive/r2-fixed-hw/acceptance_points'; end
if nargin < 2 || isempty(seed), seed=270119; end
grid=1.5:0.25:3.5; numBatches=1000; out=struct();
for ci=1:2
    cases='CD'; caseName=cases(ci);
    archive=load(fullfile('ai_docs','archive','r1-streaming-float',[caseName '-sweep.mat']));
    errors=zeros(numBatches,numel(grid)); locks=false(size(errors)); clip=zeros(size(errors)); sat=table();
    for p=1:numel(grid)
        file=fullfile(outDir,sprintf('%s_p%02d.mat',caseName,p));
        assert(isfile(file),'Missing point file %s',file);
        q=load(file); errors(:,p)=q.errors; locks(:,p)=q.locks; clip(:,p)=q.clip;
        if p==1, sat=q.sat; end
    end
    fb=sum(archive.batchErrors,1)/(numBatches*768); xb=sum(errors,1)/(numBatches*768);
    floatCross=threshold(grid,fb); fixedCross=threshold(grid,xb);
    rng(seed,'twister'); boots=nan(3000,2);
    for r=1:size(boots,1)
        idx=randi(numBatches,numBatches,1);
        boots(r,:)=[threshold(grid,sum(archive.batchErrors(idx,:),1)/(numBatches*768)), ...
            threshold(grid,sum(errors(idx,:),1)/(numBatches*768))];
    end
    d=boots(:,2)-boots(:,1); loss=fixedCross-floatCross;
    out.(caseName)=struct('fixedErrors',errors,'fixedLocks',locks,'fixedClipping',clip, ...
        'fixedBer',xb,'floatBer',fb,'fixedCrossing',fixedCross,'floatCrossing',floatCross, ...
        'lossDb',loss,'bootstrap',boots,'bootstrapCi',prctile(d,[2.5 97.5]), ...
        'saturation',sat,'clippingMean',mean(clip,1));
    writetable(table_from(out.(caseName),grid),fullfile(outDir,[caseName '-ber.csv']));
    caseData=out.(caseName); %#ok<NASGU>
    save(fullfile(outDir,[caseName '-paired.mat']),'caseName','grid','numBatches','caseData','-v7');
    fprintf('%s float %.6f fixed %.6f loss %.6f CI [%.6f %.6f]\n',caseName,floatCross,fixedCross,loss, ...
        out.(caseName).bootstrapCi(1),out.(caseName).bootstrapCi(2));
end
save(fullfile(outDir,'summary.mat'),'out','-v7');
end

function x=threshold(g,b)
x=NaN;
for k=1:numel(g)-1
    if b(k)>=1e-3 && b(k+1)<=1e-3 && b(k)>0 && b(k+1)>0
        x=g(k)+(g(k+1)-g(k))*(-3-log10(b(k)))/(log10(b(k+1))-log10(b(k))); return
    end
end
end

function t=table_from(s,g)
t=table(g(:),s.floatBer(:),s.fixedBer(:),'VariableNames',{'EbNo_dB','FloatBER','FixedBER'});
t.FixedCrossingDb=repmat(s.fixedCrossing,height(t),1);
t.FloatCrossingDb=repmat(s.floatCrossing,height(t),1);
t.LossDb=repmat(s.lossDb,height(t),1);
end
