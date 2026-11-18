function results = run_syncrake_streaming(caseName,numBatches,ebnoGrid,options)
% Run the causal floating-point streaming reference.
if nargin<1, caseName='C'; end
if nargin<2, numBatches=1000; end
if nargin<3, ebnoGrid=0:0.25:4; end
if nargin<4, options=struct(); end
assert(ismember(caseName,{'C','D'}));
root=fileparts(mfilename('fullpath'));
repo=fileparts(fileparts(root));
addpath(root);
resultDir=fullfile(repo,'results','syncrake-streaming',caseName);
if isfield(options,'resultDir'), resultDir=options.resultDir; end
if ~exist(resultDir,'dir'), mkdir(resultDir); end
delays=[2;7];
if caseName=='D', delays(2)=7.5; end
ov=struct('shaping',true,'searcherMode','hw','streaming',true,'pathDelays',delays);
if isfield(options,'cfgOverrides')
    names=fieldnames(options.cfgOverrides);
    for k=1:numel(names), ov.(names{k})=options.cfgOverrides.(names{k}); end
end
assignin('base','cfg',struct());
cfg=init_syncrake(ov);
seedIndices=1:numel(ebnoGrid);
if isfield(options,'seedIndices'), seedIndices=options.seedIndices; end
assert(numel(seedIndices)==numel(ebnoGrid));
rows=zeros(numel(ebnoGrid),7);
batchErrors=zeros(numBatches,numel(ebnoGrid));
searcherDelays=zeros(2,numBatches,numel(ebnoGrid));
locks=false(numBatches,numel(ebnoGrid));
trueDelaysSamples=sort(cfg.pathDelaySamples(:));
delayErrors=zeros(2,numBatches,numel(ebnoGrid));
agcConvergence=zeros(numBatches,numel(ebnoGrid));
agcRipple=zeros(numBatches,numel(ebnoGrid));
energy=zeros(numBatches,3);
for p=1:numel(ebnoGrid)
    cfg.EbNoDb=ebnoGrid(p);
    cfg.noiseEnabled=true;
    cfg.noiseSeedOffset=seedIndices(p)*100000;
    assignin('base','cfg',cfg);
    for b=0:numBatches-1
        n=streaming_batch(cfg,b);
        batchErrors(b+1,p)=n.errors;
        searcherDelays(:,b+1,p)=n.decision(2:3);
        delayErrors(:,b+1,p)=n.decision(2:3)-trueDelaysSamples;
        locks(b+1,p)=n.decision(1)>=0.5;
        agcConvergence(b+1,p)=n.agc.convergenceSamples;
        agcRipple(b+1,p)=n.agc.steadyGainRippleDb;
        if p==1
            energy(b+1,:)=[n.trafficEnergy,n.compositeEnergy,n.txEnergy];
        end
    end
    errors=sum(batchErrors(:,p)); bits=numBatches*768;
    rows(p,:)=[ebnoGrid(p),errors,bits,errors/bits,nnz(locks(:,p)), ...
        numBatches,mean(locks(:,p))];
    results=array2table(rows(1:p,:), ...
        'VariableNames',{'EbNo_dB','BitErrors','Bits','BER','SyncLocks','Batches','SyncLockRate'});
    writetable(results,fullfile(resultDir,'ber.csv'));
    save(fullfile(resultDir,'sweep.mat'),'cfg','caseName','numBatches','ebnoGrid', ...
        'seedIndices','results','batchErrors','searcherDelays','trueDelaysSamples','delayErrors','locks', ...
        'agcConvergence','agcRipple','energy');
    fprintf('%s [%d/%d] Eb/N0=%g BER=%.7g lock=%.3f\n',caseName,p, ...
        numel(ebnoGrid),ebnoGrid(p),rows(p,4),rows(p,7));
end
% Batch bootstrap for the BER curve and the BER=1e-3 crossing.
rng(270119,'twister');
boot=bootstrap_threshold(batchErrors,ebnoGrid,3000);
writetable(boot,fullfile(resultDir,'bootstrap.csv'));
cfg.noiseEnabled=true; cfg.EbNoDb=2; cfg.noiseSeedOffset=0;
assignin('base','cfg',cfg);
end

function out=bootstrap_threshold(batchErrors,grid,n)
out=array2table(zeros(n,3),'VariableNames',{'Replicate','Threshold_dB','Valid'});
for r=1:n
    idx=randi(size(batchErrors,1),size(batchErrors,1),1);
    ber=sum(batchErrors(idx,:),1)/(numel(idx)*768);
    t=interp_crossing(grid,ber);
    out.Replicate(r)=r; out.Threshold_dB(r)=t; out.Valid(r)=isfinite(t);
end
end

function t=interp_crossing(grid,ber)
t=NaN;
for k=1:numel(grid)-1
    if ber(k)>0 && ber(k)>=1e-3 && ber(k+1)<=1e-3 && ber(k+1)>0
        t=grid(k)+(grid(k+1)-grid(k))*(-3-log10(ber(k)))/ ...
            (log10(ber(k+1))-log10(ber(k)));
        return
    end
end
end
