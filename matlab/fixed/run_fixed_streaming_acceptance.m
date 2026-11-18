function out = run_fixed_streaming_acceptance(outDir,numBatches,ebnoGrid,seed)
%RUN_FIXED_STREAMING_ACCEPTANCE Paired R1 archive BER and bootstrap loss.
if nargin < 1 || isempty(outDir), outDir='ai_docs/archive/r2-fixed-hw/acceptance'; end
if nargin < 2 || isempty(numBatches), numBatches=1000; end
if nargin < 3 || isempty(ebnoGrid), ebnoGrid=1.5:0.25:3.5; end
if nargin < 4 || isempty(seed), seed=270119; end
if ~isfolder(outDir), mkdir(outDir); end
addpath('matlab/syncrake'); addpath('matlab/fixed');
out=struct();
for ci=1:2
    cases='CD'; caseName=cases(ci);
    archive=load(fullfile('ai_docs','archive','r1-streaming-float', ...
        [caseName '-sweep.mat']));
    assert(isequal(archive.ebnoGrid,ebnoGrid) && archive.numBatches==numBatches, ...
        'R1 archive grid or batch count does not match the paired run');
    fixedErrors=zeros(numBatches,numel(ebnoGrid));
    fixedLocks=false(numBatches,numel(ebnoGrid));
    fixedClip=zeros(numBatches,numel(ebnoGrid));
    for p=1:numel(ebnoGrid)
        d=[2;7]; if caseName=='D', d(2)=7.5; end
        assignin('base','cfg',struct());
        cfg=init_syncrake(struct('shaping',true,'searcherMode','hw','streaming',true, ...
            'pathDelays',d,'EbNoDb',ebnoGrid(p),'noiseSeedOffset',p*100000));
        cfg.hw=fixed_hw_config(cfg).hw;
        for b=0:numBatches-1
            n=fixed_streaming_batch(cfg,b);
            fixedErrors(b+1,p)=n.errors;
            fixedLocks(b+1,p)=n.decision(1)>=0.5;
            fixedClip(b+1,p)=n.agc.clippingRate;
        end
        fprintf('%s Eb/N0=%g fixed BER=%.7g\n',caseName,ebnoGrid(p), ...
            sum(fixedErrors(:,p))/(numBatches*768));
    end
    fixedBer=sum(fixedErrors,1)/(numBatches*768);
    floatBer=sum(archive.batchErrors,1)/(numBatches*768);
    fixedCross=threshold(ebnoGrid,fixedBer); floatCross=threshold(ebnoGrid,floatBer);
    rng(seed,'twister'); boots=zeros(3000,2);
    for r=1:size(boots,1)
        idx=randi(numBatches,numBatches,1);
        boots(r,:)=[threshold(ebnoGrid,sum(archive.batchErrors(idx,:),1)/(numBatches*768)), ...
            threshold(ebnoGrid,sum(fixedErrors(idx,:),1)/(numBatches*768))];
    end
    loss=fixedCross-floatCross;
    out.(caseName)=struct('fixedErrors',fixedErrors,'fixedLocks',fixedLocks, ...
        'fixedClipping',fixedClip,'fixedBer',fixedBer,'floatBer',floatBer, ...
        'fixedCrossing',fixedCross,'floatCrossing',floatCross,'lossDb',loss, ...
        'bootstrap',boots,'bootstrapCi',prctile(boots(:,2)-boots(:,1),[2.5 97.5]));
    table=table_from(out.(caseName),ebnoGrid);
    writetable(table,fullfile(outDir,[caseName '-ber.csv']));
    save(fullfile(outDir,[caseName '-paired.mat']),'-struct','out',caseName,'-v7');
end
save(fullfile(outDir,'summary.mat'),'out','-v7');
end

function t=threshold(grid,ber)
t=NaN;
for k=1:numel(grid)-1
    if ber(k)>=1e-3 && ber(k+1)<=1e-3 && ber(k)>0 && ber(k+1)>0
        t=grid(k)+(grid(k+1)-grid(k))*(-3-log10(ber(k)))/ ...
            (log10(ber(k+1))-log10(ber(k))); return
    end
end
end

function t=table_from(s,grid)
t=table(grid(:),s.floatBer(:),s.fixedBer(:), ...
    'VariableNames',{'EbNo_dB','FloatBER','FixedBER'});
t.FixedCrossingDb=repmat(s.fixedCrossing,height(t),1);
t.FloatCrossingDb=repmat(s.floatCrossing,height(t),1);
t.LossDb=repmat(s.lossDb,height(t),1);
end
