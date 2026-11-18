function results = run_syncrake_shaping(caseName,numBatches,ebnoGrid,options)
% Sweep the saved Simulink model in an isolated working directory.
% Usage: run_syncrake_shaping('C',1000,-4:0.25:6).
if nargin<1, caseName='C'; end
if nargin<2, numBatches=1000; end
if nargin<3, ebnoGrid=-4:0.25:6; end
if nargin<4, options=struct(); end
caseName=char(caseName);
assert(ismember(caseName,{'C','D','D-int'}),'Case must be C, D or D-int.');
validateattributes(numBatches,{'numeric'},{'scalar','integer','positive','<=',100000});
validateattributes(ebnoGrid,{'numeric'},{'vector','real','finite','nonempty'});
assert(all(diff(ebnoGrid(:))>0),'Eb/N0 points must be strictly increasing.');
root=fileparts(mfilename('fullpath'));
repo=fileparts(fileparts(root));
addpath(root);
resultDir=fullfile(repo,'results','syncrake-shaping',caseName);
if isfield(options,'resultDir'), resultDir=options.resultDir; end
if ~exist(resultDir,'dir'), mkdir(resultDir); end
% Full-grid indices retain independent seed blocks even in a smoke subset.
seedIndices=1:numel(ebnoGrid);
if isfield(options,'seedIndices'), seedIndices=options.seedIndices; end
assert(numel(seedIndices)==numel(ebnoGrid) && all(seedIndices>=1) && ...
    all(seedIndices==round(seedIndices)) && numel(unique(seedIndices))==numel(seedIndices));
hadCfg=evalin('base',"exist('cfg','var') ~= 0");
previousCfg=[];
if hadCfg, previousCfg=evalin('base','cfg'); end
assert(~bdIsLoaded('syncrake'),'Close syncrake before starting an isolated sweep.');
originalDir=pwd;
workDir=tempname; mkdir(workDir);
copyfile(fullfile(root,'syncrake.slx'),fullfile(workDir,'syncrake.slx'));
cleanup=onCleanup(@() restore_state(originalDir,workDir,hadCfg,previousCfg));
cd(workDir);
assignin('base','cfg',struct());
delays=[2;7];
if ~strcmp(caseName,'C'), delays(2)=delays(2)+0.5; end
cfg=init_syncrake(struct('shaping',true,'streaming',false,'pathDelays',delays, ...
    'forceIntegerChipTiming',strcmp(caseName,'D-int')));
if isfield(options,'cfgOverrides')
    legacyOverrides=options.cfgOverrides;
    if ~isfield(legacyOverrides,'streaming'), legacyOverrides.streaming=false; end
    cfg=init_syncrake(legacyOverrides);
end
load_system(fullfile(workDir,'syncrake.slx'));
logs=find_system('syncrake','SearchDepth',1,'BlockType','ToWorkspace');
for k=1:numel(logs)
    name=get_param(logs{k},'VariableName');
    if ismember(name,{'txPayload','rxPayload','syncMeta'})
        set_param(logs{k},'Commented','off');
    else
        set_param(logs{k},'Commented','on');
    end
end
totalTimer=tic;
cfg.noiseEnabled=false; assignin('base','cfg',cfg);
clean=sim('syncrake','StopTime','0');
assert(isequal(clean.txPayload.Data,clean.rxPayload.Data),'Noiseless round trip failed.');
cleanMeta=log_columns(clean.syncMeta,6);
if strcmp(cfg.searcherMode,'hw')
    assert(all(abs(cleanMeta(2:3)-sort(cfg.pathDelaySamples))<=1) && cleanMeta(1)==1);
else
    assert(isequal(cleanMeta(2:3),sort(cfg.pathDelaySamples)) && cleanMeta(1)==1);
end
validation=struct('noiselessErrors',0,'noiselessBits',768, ...
    'searcherDelaysSamples',cleanMeta(2:3),'fingerDelaysSamples',finger_delays(cleanMeta(2:3),cfg));
fprintf('%s noiseless: Searcher [%g %g], Fingers [%g %g] samples.\n', ...
    caseName,validation.searcherDelaysSamples,validation.fingerDelaysSamples);
clear clean;
stopTime=sprintf('%.12g',(numBatches-1)*cfg.batchSeconds);
rows=zeros(numel(ebnoGrid),7);
timingRows=zeros(numel(ebnoGrid),12);
elapsedSeconds=zeros(numel(ebnoGrid),1);
batchErrors=zeros(numBatches,numel(ebnoGrid));
searcherDelays=zeros(2,numBatches,numel(ebnoGrid));
locks=false(numBatches,numel(ebnoGrid));
for k=1:numel(ebnoGrid)
    cfg.noiseEnabled=true; cfg.EbNoDb=ebnoGrid(k);
    cfg.noiseSeedOffset=seedIndices(k)*100000;
    assignin('base','cfg',cfg);
    timer=tic;
    out=sim('syncrake','StopTime',stopTime);
    tx=log_columns(out.txPayload,768); rx=log_columns(out.rxPayload,768);
    meta=log_columns(out.syncMeta,6);
    assert(isequal(size(tx),size(rx)) && numel(tx)==768*numBatches);
    batchErrors(:,k)=sum(tx~=rx,1).';
    searcherDelays(:,:,k)=meta(2:3,:);
    locks(:,k)=meta(1,:)>=0.5;
    nErrors=sum(batchErrors(:,k)); nBits=numel(tx); nLocks=nnz(locks(:,k));
    rows(k,:)=[ebnoGrid(k),nErrors,nBits,nErrors/nBits,nLocks,numBatches,nLocks/numBatches];
    truth=sort(cfg.pathDelaySamples);
    errorSamples=meta(2:3,:)-truth;
    exact=all(errorSamples==0,1); within=all(abs(errorSamples)<=1,1);
    fingerError=finger_delays(meta(2:3,:),cfg)-truth;
    conditional=NaN; if nLocks>0, conditional=nnz(exact & locks(:,k).')/nLocks; end
    % A batch-level SE allows for correlated decoded bits within a batch.
    clusterSE=std(batchErrors(:,k)/768)/sqrt(numBatches);
    timingRows(k,:)=[ebnoGrid(k),nnz(exact),mean(exact),mean(within), ...
        mean(abs(errorSamples(:)))/cfg.samplesPerChip,conditional, ...
        mean(all(fingerError==0,1)),mean(abs(fingerError(:)))/cfg.samplesPerChip, ...
        clusterSE,max(0,rows(k,4)-1.96*clusterSE),min(1,rows(k,4)+1.96*clusterSE),0];
    elapsedSeconds(k)=toc(timer); timingRows(k,end)=elapsedSeconds(k);
    results=array2table(rows(1:k,:),'VariableNames', ...
        {'EbNo_dB','BitErrors','Bits','BER','SyncLocks','Batches','SyncLockRate'});
    timing=array2table(timingRows(1:k,:),'VariableNames', ...
        {'EbNo_dB','ExactDelayBatches','ExactDelayRate','WithinQuarterChipRate', ...
        'DelayMAE_chips','ExactDelayGivenLockRate','ExactFingerDelayRate', ...
        'FingerDelayMAE_chips','BatchBER_SE','BatchBER_CI95_Lower','BatchBER_CI95_Upper','ElapsedSeconds'});
    writetable(results,fullfile(resultDir,'ber.csv'));
    writetable(timing,fullfile(resultDir,'timing.csv'));
    totalElapsedSeconds=toc(totalTimer);
    save(fullfile(resultDir,'sweep.mat'),'cfg','caseName','numBatches','ebnoGrid', ...
        'seedIndices','results','timing','elapsedSeconds','totalElapsedSeconds', ...
        'batchErrors','searcherDelays','locks','validation');
    fprintf('%s [%d/%d] Eb/N0=%5g dB: BER=%.8g (%d/%d), lock=%.3f, exact=%.3f, %.2f s\n', ...
        caseName,k,numel(ebnoGrid),ebnoGrid(k),rows(k,4),nErrors,nBits, ...
        rows(k,7),timingRows(k,3),elapsedSeconds(k));
    clear out tx rx meta;
end
plot_syncrake_ber(results,resultDir);
fprintf('%s complete: %d batches/point, %.2f seconds, %s\n', ...
    caseName,numBatches,toc(totalTimer),resultDir);
end

function data=log_columns(log,width)
if log.IsTimeFirst
    data=reshape(log.Data,numel(log.Time),width).';
else
    data=reshape(log.Data,width,numel(log.Time));
end
end

function tau=finger_delays(delays,cfg)
tau=round(delays);
if cfg.forceIntegerChipTiming
    tau=round(tau/cfg.samplesPerChip)*cfg.samplesPerChip;
    tau=min(tau,floor(cfg.searchMaxDelaySamples/cfg.samplesPerChip)*cfg.samplesPerChip);
end
end

function restore_state(originalDir,workDir,hadCfg,previousCfg)
if bdIsLoaded('syncrake'), close_system('syncrake',0); end
cd(originalDir);
if exist(workDir,'dir'), rmdir(workDir,'s'); end
if hadCfg, assignin('base','cfg',previousCfg); else, evalin('base','clear cfg'); end
end
