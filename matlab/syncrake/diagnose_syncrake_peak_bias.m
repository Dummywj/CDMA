function report = diagnose_syncrake_peak_bias()
% Diagnose physical-ray delays versus peaks of the composite correlation.
root=fileparts(mfilename('fullpath')); repo=fileparts(fileparts(root));
addpath(root); dest=fullfile(repo,'results','syncrake-shaping','review-timing');
if ~exist(dest,'dir'), mkdir(dest); end
hadCfg=evalin('base',"exist('cfg','var') ~= 0"); previousCfg=[];
if hadCfg, previousCfg=evalin('base','cfg'); end
wasLoaded=bdIsLoaded('syncrake');
cleanup=onCleanup(@() restore_state(hadCfg,previousCfg,wasLoaded));
summaryRows={}; profileRows={}; componentRows={}; histogramRows={};
report=struct();
for caseCell={'C','D'}
    name=caseCell{1};
    archive=load(fullfile(fileparts(dest),name,'sweep.mat'));
    cfg=archive.cfg; cfg.forceIntegerChipTiming=false;
    assignin('base','cfg',cfg); cfg=init_syncrake();
    truth=cfg.pathDelaySamples; taus=0:cfg.searchMaxDelaySamples;
    localTaus=[truth(1)+(-2:2),truth(2)+(-2:2)];
    sync=syncrake_step('SyncWalsh',syncrake_step('SyncRepeatInterleave', ...
        syncrake_step('SyncEncode',syncrake_step('SyncSource',0))));
    pilot=cfg.pilotAmplitude*ones(cfg.chipsPerBatch,1);
    ref=sync.*cfg.pn; refEnergy=sum(abs(ref).^2);
    h=cfg.matchFilterTaps(:); q=conv(h,h); center=numel(h);
    assert(center-1==47 && abs(q(center)-1)<1e-12);
    assert(q(center-1)<q(center) && q(center+1)<q(center));
    % A(l)=sum(s(n-l)*conj(s(n)))/E; the pulse argument is tau-d+S*l.
    lags=(-24:24).'; autocorr=zeros(size(lags));
    for k=1:numel(lags)
        lag=lags(k);
        if lag>=0
            autocorr(k)=sum(ref(1:end-lag).*conj(ref(1+lag:end)))/refEnergy;
        else
            autocorr(k)=sum(ref(1-lag:end).*conj(ref(1:end+lag)))/refEnergy;
        end
    end
    syncTx=syncrake_step('IQSpread',sync);
    [syncRx,~]=clean_channel(syncTx,cfg,cfg.pathGains);
    [strongRx,~]=clean_channel(syncTx,cfg,[cfg.pathGains(1);0]);
    [weakRx,~]=clean_channel(syncTx,cfg,[0;cfg.pathGains(2)]);
    [pilotRx,~]=clean_channel(syncrake_step('IQSpread',pilot),cfg,cfg.pathGains);
    syncProfile=correlate(syncRx,ref,taus,cfg);
    strongProfile=correlate(strongRx,ref,taus,cfg);
    weakProfile=correlate(weakRx,ref,taus,cfg);
    pilotProfile=correlate(pilotRx,ref,taus,cfg);
    exact=zeros(size(syncProfile)); approximate=exact;
    for k=1:numel(taus)
        for p=1:2
            offsets=taus(k)-truth(p)+cfg.samplesPerChip*lags;
            exact(k)=exact(k)+cfg.pathGains(p)*sum(autocorr.*pulse(q,center,offsets));
            approximate(k)=approximate(k)+cfg.pathGains(p)*pulse(q,center,taus(k)-truth(p));
        end
    end
    assert(max(abs(syncProfile-exact))<1e-12,'Exact autocorrelation prediction failed.');
    assert(max(abs(syncProfile-strongProfile-weakProfile))<1e-12);
    [~,iStrong]=max(abs(strongProfile)); [~,iWeak]=max(abs(weakProfile));
    assert(taus(iStrong)==truth(1) && taus(iWeak)==truth(2), ...
        'Isolated path correlation must peak at its physical delay.');
    components={syncProfile,strongProfile,weakProfile,pilotProfile,exact,approximate};
    componentNames={'SyncBoth','SyncStrongOnly','SyncWeakOnly','PilotBoth', ...
        'ExactAutocorrelationPrediction','ZeroChipLagApproximation'};
    for k=1:numel(components)
        for d=1:numel(taus)
            z=components{k}(d);
            componentRows(end+1,:)={name,componentNames{k},taus(d),real(z),imag(z),abs(z)}; %#ok<AGROW>
        end
    end
    fprintf('%s isolated peaks [%d %d]; exact waveform prediction error %.3g.\n', ...
        name,taus(iStrong),taus(iWeak),max(abs(syncProfile-exact)));
    fprintf('%s weak-path offsets -1/0: sync |C| %.9f / %.9f; strong contribution %.9f / %.9f.\n', ...
        name,abs(syncProfile(truth(2))),abs(syncProfile(truth(2)+1)), ...
        real(strongProfile(truth(2))),real(strongProfile(truth(2)+1)));
    for ebno=[2 4 6]
        index=find(archive.ebnoGrid==ebno);
        errors=archive.searcherDelays(:,:,index)-truth;
        for p=1:2
            [values,~,groups]=unique(errors(p,:)); counts=accumarray(groups(:),1);
            for k=1:numel(values)
                histogramRows(end+1,:)={name,ebno,p,values(k),counts(k)}; %#ok<AGROW>
            end
        end
    end
    conditionNames={'noiseless','6dB','30dB','60dB'};
    ebnos=[Inf 6 30 60]; counts=[100 1000 100 100];
    for condition=1:numel(ebnos)
        cfg.noiseEnabled=isfinite(ebnos(condition)); cfg.EbNoDb=ebnos(condition);
        cfg.noiseSeedOffset=41*100000; assignin('base','cfg',cfg);
        count=counts(condition); meta=zeros(6,count);
        measured=zeros(10,count); cleanScores=measured; energyGain=zeros(count,1);
        timer=tic;
        for batch=1:count
            t=(batch-1)*cfg.batchSeconds;
            bits=syncrake_step('TrafficSource',t);
            traffic=syncrake_step('TrafficWalsh',syncrake_step('Interleave', ...
                syncrake_step('ConvEncode',bits)));
            tx=syncrake_step('IQSpread',traffic+sync+pilot);
            [clean,rawClean]=clean_channel(tx,cfg,cfg.pathGains);
            energyGain(batch)=sum(abs(rawClean).^2)/sum(abs(tx).^2);
            actualRx=syncrake_step('MatchFilter',syncrake_step('TwoPathAWGN',[tx;t]));
            if ~cfg.noiseEnabled, assert(max(abs(actualRx-clean))<1e-12); end
            searched=syncrake_step('SyncSearch',actualRx);
            meta(:,batch)=real(searched(end-5:end));
            measured(:,batch)=correlate(actualRx,ref,localTaus,cfg);
            cleanScores(:,batch)=correlate(clean,ref,localTaus,cfg);
            if batch<=3
                fullScores=correlate(actualRx,ref,taus,cfg);
                check_selection(fullScores,taus,meta(:,batch),cfg);
            end
            for d=1:10
                z=measured(d,batch); zClean=cleanScores(d,batch);
                zTraffic=zClean-syncProfile(localTaus(d)+1)-pilotProfile(localTaus(d)+1);
                profileRows(end+1,:)={name,conditionNames{condition},batch-1, ...
                    1+(d>5),mod(d-1,5)-2,localTaus(d),real(z),imag(z),abs(z), ...
                    real(zClean),imag(zClean),real(z-zClean),imag(z-zClean), ...
                    real(zTraffic),imag(zTraffic)}; %#ok<AGROW>
            end
        end
        errors=meta(2:3,:)-truth;
        earlyMinusTrue=abs(measured(7,:))-abs(measured(8,:));
        cleanDifference=abs(cleanScores(7,:))-abs(cleanScores(8,:));
        noise=measured-cleanScores;
        radial=real(noise(7,:).*exp(-1j*angle(cleanScores(7,:))))- ...
            real(noise(8,:).*exp(-1j*angle(cleanScores(8,:))));
        variance=0;
        if cfg.noiseEnabled
            bitRate=cfg.payloadPerFrame*cfg.framesPerBatch/cfg.batchSeconds;
            variance=cfg.trafficAmplitude^2*cfg.chipRate/bitRate/10^(cfg.EbNoDb/10);
        end
        v=variance/refEnergy*sum(autocorr.*pulse(q,center,4*lags));
        cov=variance/refEnergy*sum(autocorr.*pulse(q,center,-1+4*lags));
        phases=exp(-1j*angle(cleanScores(7,:))+1j*angle(cleanScores(8,:)));
        predictedSD=sqrt(mean(real(v)-real(phases*cov)));
        summaryRows(end+1,:)={name,conditionNames{condition},count, ...
            mean(all(errors==0,1)),mean(errors(1,:)==0),mean(errors(2,:)==0), ...
            mean(errors(1,:)),mean(errors(2,:)),mean(errors(2,:)==-1), ...
            mean(meta(2,:)==meta(3,:)),mean(earlyMinusTrue),std(earlyMinusTrue), ...
            mean(cleanDifference),std(cleanDifference),std(radial),predictedSD, ...
            mean(energyGain),std(energyGain),toc(timer)}; %#ok<AGROW>
        key=[name '_' conditionNames{condition}];
        report.(key)=struct('cfg',cfg,'meta',meta,'taus',localTaus, ...
            'correlation',measured,'cleanCorrelation',cleanScores,'energyGain',energyGain);
        if ebnos(condition)==6
            assert(isequal(meta(2:3,:),archive.searcherDelays(:,:,archive.ebnoGrid==6)), ...
                'The diagnostic must replay all archived Searcher outputs exactly.');
            load_system(fullfile(root,'syncrake.slx'));
            out=sim('syncrake','StopTime','0.16');
            actualMeta=log_columns(out.syncMeta,6);
            assert(isequal(actualMeta,meta(:,1:3)));
        end
        fprintf('%s %s n=%d exact=%.3f, path1=%.3f path2=%.3f, weak early=%.3f, gap=%+.6g (SD %.6g), clean gap=%+.6g, noise SD=%.6g predicted %.6g, gain=%.6g, %.1fs\n', ...
            name,conditionNames{condition},count,mean(all(errors==0,1)), ...
            mean(errors(1,:)==0),mean(errors(2,:)==0),mean(errors(2,:)==-1), ...
            mean(earlyMinusTrue),std(earlyMinusTrue),mean(cleanDifference), ...
            std(radial),predictedSD,mean(energyGain),toc(timer));
        save(fullfile(dest,'diagnostic.mat'),'report');
    end
end
summary=cell2table(summaryRows,'VariableNames',{'Case','Condition','Batches', ...
    'ExactBothRate','ExactPath1Rate','ExactPath2Rate','Path1MeanError_samples', ...
    'Path2MeanError_samples','Path2EarlyOneRate','FallbackRate', ...
    'EarlyMinusTrueMean','EarlyMinusTrueSD','CleanEarlyMinusTrueMean', ...
    'CleanEarlyMinusTrueSD','RadialNoiseDifferenceSD','PredictedNoiseDifferenceSD', ...
    'ReceivedEnergyGainMean','ReceivedEnergyGainSD','ElapsedSeconds'});
writetable(summary,fullfile(dest,'summary.csv'));
writetable(cell2table(profileRows,'VariableNames',{'Case','Condition','Batch', ...
    'Path','Offset_samples','Delay_samples','CorrReal','CorrImag','CorrMagnitude', ...
    'CleanReal','CleanImag','NoiseReal','NoiseImag','TrafficReal','TrafficImag'}), ...
    fullfile(dest,'batch-profiles.csv'));
writetable(cell2table(componentRows,'VariableNames',{'Case','Component', ...
    'Delay_samples','CorrReal','CorrImag','CorrMagnitude'}),fullfile(dest,'components.csv'));
writetable(cell2table(histogramRows,'VariableNames',{'Case','EbNo_dB','Path', ...
    'Error_samples','Count'}),fullfile(dest,'archived-delay-errors.csv'));
disp(summary);
fprintf('Peak-bias diagnosis passed: exact pulse/autocorrelation prediction, isolated peaks, raw-score selection, archived 6 dB replay and Simulink cross-check.\n');
end

function [matched,raw]=clean_channel(tx,cfg,gains)
raw=zeros(cfg.channelSamples,1);
for k=1:numel(gains)
    raw((1:numel(tx))+cfg.pathDelaySamples(k))= ...
        raw((1:numel(tx))+cfg.pathDelaySamples(k))+gains(k)*tx;
end
filtered=filter(cfg.matchFilterTaps(:),1,raw);
matched=filtered(cfg.matchFilterGroupDelay+(1:cfg.rxSamples));
end

function z=correlate(rx,ref,taus,cfg)
z=zeros(numel(taus),1); energy=sum(abs(ref).^2);
for k=1:numel(taus)
    segment=rx(taus(k)+1:cfg.samplesPerChip:taus(k)+cfg.chipsPerBatch*cfg.samplesPerChip);
    z(k)=sum(segment.*conj(ref))/energy;
end
end

function values=pulse(q,center,offsets)
indices=center+offsets; values=zeros(size(indices)); valid=indices>=1 & indices<=numel(q);
values(valid)=q(indices(valid));
end

function check_selection(z,taus,meta,cfg)
metric=abs(z); [peak1,i1]=max(metric);
mask=abs(taus-taus(i1))>=cfg.minPathSeparationSamples;
candidate=metric; candidate(~mask)=-Inf; [peak2,i2]=max(candidate);
floorMask=mask & abs(taus-taus(i2))>=cfg.minPathSeparationSamples;
floorValue=mean(metric(floorMask)); ratios=[peak1;peak2]/floorValue;
if ratios(2)<cfg.peakToFloorThreshold, i2=i1; end
assert(isequal(meta(2:3),sort([taus(i1);taus(i2)])));
assert(meta(6)==taus(i1) && max(abs(meta(4:5)-ratios))<1e-10);
end

function data=log_columns(log,width)
if log.IsTimeFirst, data=reshape(log.Data,numel(log.Time),width).';
else, data=reshape(log.Data,width,numel(log.Time)); end
end

function restore_state(hadCfg,previousCfg,wasLoaded)
if ~wasLoaded && bdIsLoaded('syncrake'), close_system('syncrake',0); end
if hadCfg, assignin('base','cfg',previousCfg); else, evalin('base','clear cfg'); end
end
