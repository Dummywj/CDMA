function timing = diagnose_syncrake_shaping_reference(numBatches,ebnoPoints)
% Replay only original-mode Searcher diagnostics; never rerun archived BER.
if nargin<1, numBatches=1000; end
if nargin<2, ebnoPoints=[-4 0 2 4 6]; end
validateattributes(numBatches,{'numeric'},{'scalar','integer','positive','<=',100000});
root=fileparts(mfilename('fullpath')); addpath(root);
dest=fullfile(fileparts(fileparts(root)),'results','syncrake-shaping');
if ~exist(dest,'dir'), mkdir(dest); end
hadCfg=evalin('base',"exist('cfg','var') ~= 0"); previousCfg=[];
if hadCfg, previousCfg=evalin('base','cfg'); end
cleanup=onCleanup(@() restore_cfg(hadCfg,previousCfg));
assignin('base','cfg',struct()); cfg=init_syncrake();
grid=-4:0.25:6; rows=zeros(numel(ebnoPoints),8);
sync=syncrake_step('SyncWalsh',syncrake_step('SyncRepeatInterleave', ...
    syncrake_step('SyncEncode',syncrake_step('SyncSource',0))));
pilot=syncrake_step('PilotWalsh',cfg.pilotAmplitude);
archived=readtable(fullfile(fileparts(dest),'syncrake','ber.csv'));
for p=1:numel(ebnoPoints)
    index=find(abs(grid-ebnoPoints(p))<1e-9,1);
    assert(~isempty(index),'Point must be on the archived grid.');
    cfg.EbNoDb=ebnoPoints(p); cfg.noiseSeedOffset=index*100000;
    assignin('base','cfg',cfg); meta=zeros(6,numBatches); timer=tic;
    for b=1:numBatches
        t=(b-1)*cfg.batchSeconds;
        bits=syncrake_step('TrafficSource',t);
        traffic=syncrake_step('TrafficWalsh',syncrake_step('Interleave', ...
            syncrake_step('ConvEncode',syncrake_step('FramePack',bits))));
        tx=syncrake_step('IQSpread',traffic+sync+pilot);
        rx=syncrake_step('MatchFilter',syncrake_step('TwoPathAWGN',[tx;t]));
        searched=syncrake_step('SyncSearch',rx);
        meta(:,b)=real(searched(end-5:end));
    end
    error=meta(2:3,:)-sort(cfg.pathDelaySamples); locks=meta(1,:)>=0.5;
    rows(p,:)=[ebnoPoints(p),nnz(locks),numBatches,mean(locks), ...
        mean(all(error==0,1)),mean(all(abs(error)<=0.25,1)), ...
        mean(abs(error(:))),toc(timer)];
    if numBatches==1000
        assert(nnz(locks)==archived.SyncLocks(index), ...
            'Diagnostic Searcher must reproduce the archived lock counts.');
    end
    fprintf('B timing-only Eb/N0=%g: lock=%.3f, exact=%.3f, MAE=%.4f chips, %.2f s\n', ...
        ebnoPoints(p),rows(p,4),rows(p,5),rows(p,7),rows(p,8));
end
timing=array2table(rows,'VariableNames',{'EbNo_dB','SyncLocks','Batches', ...
    'SyncLockRate','ExactDelayRate','WithinQuarterChipRate','DelayMAE_chips','ElapsedSeconds'});
writetable(timing,fullfile(dest,'B-timing.csv'));
end

function restore_cfg(hadCfg,previousCfg)
if hadCfg, assignin('base','cfg',previousCfg); else, evalin('base','clear cfg'); end
end
