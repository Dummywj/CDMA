function summarize_r2_review(inDir,outDir)
%SUMMARIZE_R2_REVIEW Summarize the paired per-point R2 review archives.
if ~isfolder(outDir), mkdir(outDir); end
files = dir(fullfile(inDir,'*.mat'));
rows = {}; ratios = {}; regions = {}; cross = {}; contrasts = {};
points = cell(numel(files),1);
rng(270119,'twister');
bootCount = 3000;
for k = 1:numel(files)
    s = load(fullfile(files(k).folder,files(k).name));
    if ~isfield(s,'variant'), continue; end
    n = s.count;
    caseName = s.caseName;
    db = s.cfg.EbNoDb;
    snapshot = s;
    snapshot.cfg = struct('EbNoDb',db,'seed',s.cfg.seed,'noiseSeedOffset',s.cfg.noiseSeedOffset, ...
        'pathDelaySamples',s.cfg.pathDelaySamples,'groups',s.cfg.hw.groups, ...
        'agcTarget',s.cfg.hw.agcTargetCodePower,'viterbiScale',s.cfg.hw.viterbiScale, ...
        'rakeFullPrecision',isfield(s.cfg.hw,'rakeFullPrecision') && s.cfg.hw.rakeFullPrecision);
    points{k} = snapshot;
    selected = archive_errors('acceptance_selected40',caseName,s.point,n);
    wide16 = archive_errors('acceptance_points',caseName,s.point,n);
    assert(all(s.reciprocal(:,1)==s.reciprocal(:,2)));
    if strcmp(s.variant,'wide16')
        assert(isequal(s.errors,wide16),'Wide target-16 rerun differs from its paired archive.');
    end
    baseline = s.floatErrors;
    if startsWith(s.variant,'only_') || ismember(s.variant,{'pilotF12','fineRake40','fineSearch40','fullRake40'})
        baseline = load_errors(inDir,'wide40',caseName,s.point);
    elseif ismember(s.variant,{'fineRake16','fineSearch16','fullRake16'})
        baseline = wide16;
    elseif strcmp(s.variant,'mapping')
        baseline = selected;
    elseif startsWith(s.variant,'ideal')
        if startsWith(s.variant,'idealFineSearch')
            comparison = ['fineSearch' s.variant(16:end)];
        else
            comparison = ['wide' s.variant(6:end)];
        end
        measured = load_errors(inDir,comparison,caseName,s.point);
        baseline = s.errors;
        if isempty(measured) && strcmp(s.variant,'ideal16'), measured = wide16; end
        [ratio,ci] = paired_ratio(measured,baseline,bootCount);
        ratios(end+1,:) = {['adc' s.variant(6:end)],caseName,db,32,n, ...
            sum(baseline),sum(measured),ratio,ci(1),ci(2)}; %#ok<AGROW>
    end
    if strcmp(s.variant,'only_txSum')
        assert(isequal(s.errors,baseline),'The exact Tx sum format changed a paired result.');
    end
    for j = 1:numel(s.scales)
        ratio = NaN; ci = [NaN NaN];
        if ~isempty(baseline)
            [ratio,ci] = paired_ratio(s.errors(:,j),baseline,bootCount);
        end
        rows(end+1,:) = {s.variant,caseName,db,s.scales(j),n, ...
            sum(s.floatErrors),sum(selected),sum(wide16),sum(s.errors(:,j)), ...
            sum(s.locks),sum(s.reliabilityClips(:,j)), ...
            nnz(s.reciprocal(:,1)~=s.reciprocal(:,2)), ...
            median(sum(abs(s.h).^2,2)),nnz(any(s.delay~=s.cfg.pathDelaySamples(:).',2))}; %#ok<AGROW>
        ratios(end+1,:) = {s.variant,caseName,db,s.scales(j),n, ...
            sum(baseline),sum(s.errors(:,j)),ratio,ci(1),ci(2)}; %#ok<AGROW>
    end
    sums = reshape(sum(s.adc,1),3,7);
    if any(sums(:,1))
        labels = {'Warmup','Searcher','Traffic'};
        for j = 1:3
            a = sums(j,:);
            regions(end+1,:) = {s.variant,caseName,db,labels{j},n, ...
                a(1),a(2),a(2)/a(1),a(3)/a(1),a(4)/a(1),10*log10(a(3)/a(4)), ...
                a(5),a(6)/a(5),a(7)/a(5),10*log10(a(6)/a(7))}; %#ok<AGROW>
        end
    end
end
config = {'R1','wide16','wide40','selected16','selected40'};
for caseName = 'CD'
    db = 1.5:0.25:2.5;
    n = 300;
    curves = nan(n,numel(db),numel(config));
    r1 = load(fullfile('ai_docs','archive','r1-streaming-float',[caseName '-sweep.mat']));
    for k = 1:numel(config)
        variant = config{k};
        for p = 1:numel(db)
            switch variant
                case 'R1'
                    v = r1.batchErrors(1:n,p);
                case 'wide16'
                    v = archive_errors('acceptance_points',caseName,p,n);
                case 'selected40'
                    v = archive_errors('acceptance_selected40',caseName,p,n);
                otherwise
                    v = load_errors(inDir,variant,caseName,p);
            end
            if numel(v)==n, curves(:,p,k) = v; end
        end
    end
    tools = @(v) crossing(db,sum(v,1)/(n*768));
    crossings = nan(1,numel(config));
    draws = nan(bootCount,numel(config));
    indices = randi(n,n,bootCount);
    for k = 1:numel(config)
        fixed = curves(:,:,k);
        if any(isnan(fixed),'all'), continue; end
        crossings(k) = tools(fixed);
        for j = 1:bootCount
            draws(j,k) = tools(fixed(indices(:,j),:));
        end
        if k==1, continue; end
        loss = draws(:,k)-draws(:,1);
        ci = prctile(loss,[2.5 97.5]);
        cross(end+1,:) = {config{k},caseName,n,crossings(1),crossings(k), ...
            crossings(k)-crossings(1),ci(1),ci(2),nnz(isfinite(loss))}; %#ok<AGROW>
    end
    for k = [2 3;4 5;2 4;3 5].'
        if any(isnan(crossings(k))), continue; end
        delta = draws(:,k(2))-draws(:,k(1));
        ci = prctile(delta,[2.5 97.5]);
        contrasts(end+1,:) = {caseName,config{k(1)},config{k(2)},n, ...
            crossings(k(2))-crossings(k(1)),ci(1),ci(2),nnz(isfinite(delta))}; %#ok<AGROW>
    end
end
adcCross = {};
for caseName = 'CD'
    if caseName=='C', pointList=[2 3]; else, pointList=[3 5]; end
    grid=1.5+(pointList-1)/4;
    for target=[16 24 32 40 48 64]
        ideal=[]; actual=[];
        for p=pointList
            a=load_errors(inDir,sprintf('ideal%d',target),caseName,p);
            b=load_errors(inDir,sprintf('wide%d',target),caseName,p);
            if isempty(b) && target==16, b=archive_errors('acceptance_points',caseName,p,300); end
            if numel(a)~=300 || numel(b)~=300, break; end
            ideal=[ideal,a]; %#ok<AGROW>
            actual=[actual,b]; %#ok<AGROW>
        end
        if size(ideal,2)~=numel(pointList), continue; end
        estimate=@(x) crossing(grid,mean(x,1)/768);
        idealCross=estimate(ideal);
        actualCross=estimate(actual);
        draws=nan(bootCount,1);
        for j=1:bootCount
            ix=randi(300,300,1);
            draws(j)=estimate(actual(ix,:))-estimate(ideal(ix,:));
        end
        ci=prctile(draws,[2.5 97.5]);
        adcCross(end+1,:)={caseName,target,idealCross,actualCross,actualCross-idealCross, ...
            ci(1),ci(2),nnz(isfinite(draws))}; %#ok<AGROW>
    end
end
timing = {};
timingPairs = {'wide40','wide16'; 'wide16','fineSearch16'; ...
    'wide40','fineSearch40'; 'fineSearch40','fineSearch16'; ...
    'ideal16','wide16'; 'ideal40','wide40'; ...
    'idealFineSearch16','fineSearch16'; 'idealFineSearch40','fineSearch40'; ...
    'idealFineSearch40','idealFineSearch16'; 'wide16','fineRake16'; 'wide40','fineRake40'; ...
    'wide16','fullRake16'; 'wide40','fullRake40'};
for caseName='CD'
    for p=1:5
        for k=1:size(timingPairs,1)
            [reference,comparison]=timingPairs{k,:};
            aFile=fullfile(inDir,sprintf('%s_%c_p%02d.mat',reference,caseName,p));
            bFile=fullfile(inDir,sprintf('%s_%c_p%02d.mat',comparison,caseName,p));
            if ~isfile(aFile) || ~isfile(bFile), continue; end
            a=load(aFile,'errors','delay','locks','cfg');
            b=load(bFile,'errors','delay','locks','cfg');
            changed=any(a.delay~=b.delay,2) | a.locks~=b.locks;
            delta=b.errors-a.errors;
            timing(end+1,:)={caseName,a.cfg.EbNoDb,reference,comparison,numel(delta), ...
                nnz(changed),sum(delta(changed)),sum(delta(~changed)),sum(delta)}; %#ok<AGROW>
        end
    end
end
write_csv(rows, {'Variant','Case','EbNoDb','Scale','Batches','FloatErrors','Selected40Errors', ...
    'Wide16Errors','Errors','Locks','ReliabilityClips','ReciprocalMismatches','MedianDen','DelayMismatches'}, ...
    outDir,'point-summary');
write_csv(ratios, {'Variant','Case','EbNoDb','Scale','Batches','ReferenceErrors','Errors', ...
    'ErrorRatio','RatioCI025','RatioCI975'},outDir,'paired-ratios');
write_csv(regions, {'Variant','Case','EbNoDb','Region','Batches','Components','Clips','ClipRate', ...
    'PowerCode2','MSECode2','SQNRdB','UnclippedComponents','UnclippedPowerCode2','GranularMSECode2', ...
    'GranularSQNRdB'},outDir,'adc-regions');
write_csv(cross, {'Variant','Case','Batches','FloatCrossDb','FixedCrossDb','LossDb','CI025','CI975', ...
    'FiniteBootstrapReplicates'},outDir,'cross-thresholds');
write_csv(contrasts, {'Case','Reference','Comparison','Batches','DeltaDb','CI025','CI975', ...
    'FiniteBootstrapReplicates'},outDir,'cross-contrasts');
write_csv(timing, {'Case','EbNoDb','Reference','Comparison','Batches','TimingOrLockChanges', ...
    'ErrorDeltaChanged','ErrorDeltaUnchanged','ErrorDelta'},outDir,'timing-contrasts');
write_csv(adcCross, {'Case','TargetCode2','IdealCrossDb','FixedCrossDb','ADCLossDb', ...
    'CI025','CI975','FiniteBootstrapReplicates'},outDir,'adc-crossings');
points=points(~cellfun('isempty',points));
save(fullfile(outDir,'paired-points.mat'),'points','-v7');
end

function [r,ci] = paired_ratio(candidate,baseline,bootCount)
n = numel(candidate);
if n == 0 || numel(baseline) ~= n
    r = NaN; ci = [NaN NaN];
    return
end
r = sum(candidate)/sum(baseline);
idx = randi(n,n,bootCount);
a = sum(candidate(idx),1); b = sum(baseline(idx),1);
draws = a./b;
ci = prctile(draws,[2.5 97.5]);
end

function e = archive_errors(dirName,caseName,p,n)
q = load(fullfile('ai_docs','archive','r2-fixed-hw',dirName,sprintf('%c_p%02d.mat',caseName,p)),'errors');
e = q.errors(1:n);
end

function e = load_errors(inDir,variant,caseName,p)
file = fullfile(inDir,sprintf('%s_%c_p%02d.mat',variant,caseName,p));
e = [];
if isfile(file)
    s = load(file,'errors');
    e = s.errors;
end
end

function x = crossing(db,ber)
x = NaN;
p = find(ber(1:end-1)>=1e-3 & ber(2:end)<=1e-3,1);
if isempty(p), return; end
floorBer = 0.5/(300*768);
a = log10(max(ber(p:p+1),floorBer));
x = db(p) + (db(p+1)-db(p))*(-3-a(1))/(a(2)-a(1));
end

function write_csv(values, names, outDir, file)
if isempty(values), return; end
writetable(cell2table(values,'VariableNames',names),fullfile(outDir,[file '.csv']));
end
