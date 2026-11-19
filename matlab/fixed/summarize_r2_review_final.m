function summarize_r2_review_final(inDir,outDir,scale,variant)
%SUMMARIZE_R2_REVIEW_FINAL Paired 1000-batch acceptance for one mapping.
% All four candidate decoders see the same fixed front-end soft samples.
if nargin<4, variant='acceptFullRake'; end
if ~isfolder(outDir), mkdir(outDir); end
out=struct();
for caseName='CD'
    r1=load(fullfile('ai_docs','archive','r1-streaming-float',[caseName '-sweep.mat']));
    grid=r1.ebnoGrid;
    n=r1.numBatches;
    points=numel(grid);
    floatErrors=r1.batchErrors;
    assert(n==1000);
    configs=cell(1,points);
    fixedLocks=false(n,points);
    timingErrors=false(n,points);
    selectedClip=zeros(n,points);
    recips=zeros(n,points,2);
    adcRows=zeros(3*points,7);
    regionNames={'Warmup';'Searcher';'Traffic'};
    for p=1:points
        file=fullfile(inDir,sprintf('%s_%c_p%02d.mat',variant,caseName,p));
        s=load(file);
        assert(s.count==n && s.point==p && isequal(s.floatErrors,floatErrors(:,p)));
        assert(s.cfg.noiseSeedOffset==100000*r1.seedIndices(p));
        assert(s.cfg.hw.groups.searchEnergy.F==16 && s.cfg.hw.groups.searchEnergy.I==8);
        assert(s.cfg.hw.rakeFullPrecision==strcmp(variant,'acceptFullRake'));
        selected=find(s.scales==scale,1);
        assert(~isempty(selected));
        if p==1
            scales=s.scales;
            allErrors=zeros(n,points,numel(scales));
            allClips=zeros(size(allErrors));
        end
        assert(isequal(scales,s.scales));
        allErrors(:,p,:)=reshape(s.errors,n,1,[]);
        allClips(:,p,:)=reshape(s.reliabilityClips,n,1,[]);
        fixedLocks(:,p)=s.locks;
        timingErrors(:,p)=any(s.delay~=s.cfg.pathDelaySamples(:).',2);
        selectedClip(:,p)=s.reliabilityClips(:,selected);
        recips(:,p,:)=reshape(s.reciprocal,n,1,2);
        sums=reshape(sum(s.adc,1),3,7);
        a=sums(:,1);
        adcRows(3*(p-1)+(1:3),:)=[repmat(grid(p),3,1),a,sums(:,2),sums(:,2)./a, ...
            10*log10(sums(:,3)./sums(:,4)),sums(:,7)./sums(:,5), ...
            10*log10(sums(:,6)./sums(:,7))];
        configs{p}=struct('EbNoDb',s.cfg.EbNoDb,'noiseSeedOffset',s.cfg.noiseSeedOffset, ...
            'groups',s.cfg.hw.groups,'agcTarget',s.cfg.hw.agcTargetCodePower, ...
            'seed',s.cfg.seed,'rakeFullPrecision',s.cfg.hw.rakeFullPrecision);
    end
    assert(all(recips(:,:,1)==recips(:,:,2),'all'));
    fixedErrors=allErrors(:,:,selected);
    crossing=@(e) threshold(grid,mean(e,1)/768);
    floatCross=crossing(floatErrors);
    crossings=arrayfun(@(k) crossing(allErrors(:,:,k)),1:numel(scales));
    floatBer=mean(floatErrors,1)/768;
    fixedBer=mean(fixedErrors,1)/768;
    rng(270119,'twister');
    boot=nan(3000,numel(scales)+1);
    for b=1:size(boot,1)
        ix=randi(n,n,1);
        boot(b,1)=crossing(floatErrors(ix,:));
        for k=1:numel(scales)
            boot(b,k+1)=crossing(allErrors(ix,:,k));
        end
    end
    loss=crossings-floatCross;
    ci=prctile(boot(:,2:end)-boot(:,1),[2.5 97.5],1);
    crossingsCi=prctile(boot,[2.5 97.5],1);
    fixedCross=crossings(selected);
    lossDb=loss(selected);
    bootstrapCi=ci(:,selected).';
    assert(lossDb<0.40,'Fixed threshold loss exceeds the R2 limit.');
    clipsByScale=reshape(sum(allClips,[1 2]),[],1);
    operatingPoints=grid>=1.5 & grid<=2.5;
    operatingClips=reshape(sum(allClips(:,operatingPoints,:),[1 2]),[],1);
    ref=find(scales==32,1);
    mappingDelta=crossings-crossings(ref);
    mappingCi=prctile(boot(:,2:end)-boot(:,1+ref),[2.5 97.5],1);
    mapping=table(scales(:),crossings(:),loss(:),ci(1,:).',ci(2,:).',clipsByScale, ...
        clipsByScale/(n*points*1536),operatingClips,operatingClips/(n*nnz(operatingPoints)*1536), ...
        mappingDelta(:),mappingCi(1,:).',mappingCi(2,:).', ...
        'VariableNames',{'Scale','CrossDb','LossDb','CI025','CI975', ...
        'ClippedReliabilities','ReliabilityClipRate','OperatingClips','OperatingClipRate', ...
        'DeltaVs32Db','DeltaCI025','DeltaCI975'});
    ber=table(grid(:),floatBer(:),fixedBer(:),sum(floatErrors,1).',sum(fixedErrors,1).', ...
        sum(timingErrors,1).',sum(selectedClip,1).','VariableNames', ...
        {'EbNoDb','FloatBER','FixedBER','FloatErrors','FixedErrors','TimingMismatches','ReliabilityClips'});
    regionStats=array2table(adcRows,'VariableNames',{'EbNoDb','Components','Clips', ...
        'ClipRate','SQNRdB','GranularMSECode2','GranularSQNRdB'});
    regionStats.Region=repmat(string(regionNames),points,1);
    thresholdStats=table(floatCross,fixedCross,lossDb,crossingsCi(1,1),crossingsCi(2,1), ...
        crossingsCi(1,1+selected),crossingsCi(2,1+selected),bootstrapCi(1),bootstrapCi(2), ...
        nnz(isfinite(boot(:,1+selected)-boot(:,1))),nnz(recips(:,:,1)), ...
        'VariableNames',{'FloatCrossDb','FixedCrossDb','LossDb','FloatCI025','FloatCI975', ...
        'FixedCI025','FixedCI975','LossCI025','LossCI975','FiniteBootstrapReplicates','ReciprocalCodesCompared'});
    writetable(regionStats,fullfile(outDir,[caseName '-adc-regions.csv']));
    writetable(mapping,fullfile(outDir,[caseName '-mapping.csv']));
    writetable(ber,fullfile(outDir,[caseName '-ber.csv']));
    writetable(thresholdStats,fullfile(outDir,[caseName '-thresholds.csv']));
    caseData=struct('grid',grid,'configs',{configs},'scale',scale,'scales',scales, ...
        'floatErrors',floatErrors,'fixedErrors',fixedErrors,'fixedLocks',fixedLocks, ...
        'allErrors',allErrors,'allClips',allClips,'timingErrors',timingErrors,'reciprocals',recips, ...
        'floatCrossing',floatCross,'fixedCrossing',fixedCross,'lossDb',lossDb, ...
        'bootstrap',boot,'bootstrapCi',bootstrapCi, ...
        'floatCrossingCi',crossingsCi(:,1).','fixedCrossingCi',crossingsCi(:,1+selected).');
    save(fullfile(outDir,[caseName '-paired.mat']),'caseData','-v7');
    out.(caseName)=rmfield(caseData,{'floatErrors','fixedErrors','allErrors','fixedLocks', ...
        'allClips','timingErrors','reciprocals','bootstrap','configs'});
    fprintf('%c float %.6f fixed %.6f loss %.6f CI [%.6f %.6f]\n', ...
        caseName,floatCross,fixedCross,lossDb,bootstrapCi);
end
save(fullfile(outDir,'summary.mat'),'out','-v7');
end

function x=threshold(grid,ber)
x=NaN;
p=find(ber(1:end-1)>=1e-3 & ber(2:end)<=1e-3,1);
if isempty(p), return; end
y=log10(max(ber(p:p+1),0.5/(1000*768)));
x=grid(p)+(grid(p+1)-grid(p))*(-3-y(1))/(y(2)-y(1));
end
