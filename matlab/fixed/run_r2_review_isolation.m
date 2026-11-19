function run_r2_review_isolation(caseName,point,count,outDir)
%RUN_R2_REVIEW_ISOLATION Measure one-group changes on a shared paired input.
addpath('matlab/syncrake','matlab/fixed');
r1=load(fullfile('ai_docs','archive','r1-streaming-float',[caseName '-sweep.mat']));
base=fixed_hw_config(r1.cfg);
base.EbNoDb=r1.ebnoGrid(point);
base.noiseSeedOffset=100000*r1.seedIndices(point);
base.hw.agcTargetCodePower=40;
base.hw.rakeFullPrecision=false;
base.hw.collectSearchTrace=false;
nativeDir=fullfile('results','r2-review','native');
if isfile(fullfile(nativeDir,['r2_search_kernel.' mexext]))
    addpath(nativeDir);
    base.hw.reviewNativeSearch=true;
end
selected=base.hw.groups;
selected.searchEnergy=format(23,8);
wide=selected;
wide.txSum=format(3,10);
wide.txFirOut=format(3,10);
wide.mfOut=format(9,10);
wide.searchAcc=format(14,10);
wide.searchEnergy=format(29,8);
wide.pilotH=format(3,10);
wide.rakeCombine=format(9,8);
wide.soft=format(8,8);
base.hw.groups=wide;
groups={'pilotH','searchEnergy','mfOut','searchAcc','rakeCombine','soft','txSum','txFirOut', ...
    'finalSearchEnergy','pilotF12'};
configs=cell(size(groups));
for k=1:numel(groups)
    configs{k}=base;
    g=groups{k};
    if strcmp(g,'finalSearchEnergy')
        configs{k}.hw.groups.searchEnergy=format(8,16);
    elseif strcmp(g,'pilotF12')
        configs{k}.hw.groups.pilotH=format(3,12);
    else
        configs{k}.hw.groups.(g)=selected.(g);
    end
end
m=numel(groups);
errorsAll=zeros(count,m);
locksAll=false(count,m);
clipsAll=zeros(count,m);
delayAll=zeros(count,2,m);
hAll=complex(zeros(count,2,m));
recips=zeros(count,2,m);
adc=zeros(count,3,7);
floatErrors=r1.batchErrors(1:count,point);
scales=32;
for b=1:count
    fx_log_reset;
    fx_debug('reset');
    reference=fixed_streaming_batch(base,b-1,false);
    for k=1:m
        cfg=configs{k};
        changedGroup=groups{k};
        switch changedGroup
            case {'txSum','txFirOut'}
                rf=[];
            otherwise
                rf=reference;
        end
        if strcmp(changedGroup,'pilotF12'), changedGroup='pilotH'; end
        n=fixed_streaming_batch(cfg,b-1,true,false,rf,changedGroup);
        locksAll(b,k)=n.decision(1)>=0.5;
        hAll(b,:,k)=n.h;
        delayAll(b,:,k)=n.decision(2:3);
        raw=floor(128-scales*n.deinterleavedSoft);
        clipsAll(b,k)=nnz(raw<0 | raw>255);
        errorsAll(b,k)=n.errors;
        if locksAll(b,k) && any(n.h)
            old=fx_node(1/sum(abs(n.h).^2),fx_fmt(24,14),'review.legacyReciprocal');
            assert(n.rakeInvQ==old.q);
            recips(b,:,k)=[n.rakeInvQ,old.q];
        end
        fx_log_reset;
        fx_debug('reset');
    end
    if mod(b,50)==0
        fprintf('isolation %c p%02d %d/%d errors %s\n',caseName,point,b,count, ...
            mat2str(sum(errorsAll(1:b,:),1)));
    end
end
for k=1:m
    variant=['only_' groups{k}];
    if strcmp(groups{k},'pilotF12'), variant='pilotF12'; end
    cfg=configs{k};
    errors=errorsAll(:,k);
    reliabilityClips=clipsAll(:,k);
    locks=locksAll(:,k);
    delay=delayAll(:,:,k);
    h=hAll(:,:,k);
    reciprocal=recips(:,:,k);
    file=fullfile(outDir,sprintf('%s_%c_p%02d.mat',variant,caseName,point));
    save([file '.isolation-partial'],'variant','caseName','point','cfg','scales','count', ...
        'floatErrors','errors','reliabilityClips','locks','delay','h','reciprocal','adc','-v7');
    movefile([file '.isolation-partial'],file);
end
end

function f=format(I,F)
f=fx_fmt(I+F,F);
f.I=I;
end
