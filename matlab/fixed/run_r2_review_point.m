function run_r2_review_point(caseName, point, variant, count, outDir)
%RUN_R2_REVIEW_POINT Paired experiment for one R1 point and R2 variant.
addpath('matlab/syncrake','matlab/fixed');
if isempty(regexp(variant,'^(wide|ideal|idealFineSearch|fineRake|fineSearch|fullRake)\d+$','once')) ...
        && ~ismember(variant,{'accept','acceptFullRake','mapping','selected16','pilotF12'}) ...
        && ~startsWith(variant,'only_')
    error('Unknown R2 review variant %s.',variant);
end
r1 = load(fullfile('ai_docs','archive','r1-streaming-float',[caseName '-sweep.mat']));
assert(count <= r1.numBatches);
cfg = r1.cfg;
cfg.EbNoDb = r1.ebnoGrid(point);
cfg.noiseSeedOffset = 100000*r1.seedIndices(point);
cfg = fixed_hw_config(cfg);
cfg.hw.rakeFullPrecision = false;
finalGroups = cfg.hw.groups;
selected = finalGroups;
selected.searchEnergy = format(23,8);
cfg.hw.groups = selected;
wide = selected;
wide.txSum = format(3,10);
wide.txFirOut = format(3,10);
wide.mfOut = format(9,10);
wide.searchAcc = format(14,10);
wide.searchEnergy = format(29,8);
wide.pilotH = format(3,10);
wide.rakeCombine = format(9,8);
wide.soft = format(8,8);
target = 40;
adcBypass = startsWith(variant,'ideal');
measure = startsWith(variant,'wide') || adcBypass || strcmp(variant,'mapping') || startsWith(variant,'accept');
if strcmp(variant,'selected16')
    target = 16;
elseif startsWith(variant,'wide')
    target = str2double(variant(5:end));
    cfg.hw.groups = wide;
elseif startsWith(variant,'idealFineSearch')
    target = str2double(variant(16:end));
    cfg.hw.groups = wide;
    cfg.hw.groups.searchEnergy = format(29,16);
elseif adcBypass
    target = str2double(variant(6:end));
    cfg.hw.groups = wide;
elseif startsWith(variant,'only_') && ~strcmp(variant,'only_finalSearchEnergy')
    group = variant(6:end);
    cfg.hw.groups = wide;
    cfg.hw.groups.(group) = selected.(group);
elseif startsWith(variant,'fineRake')
    target = str2double(variant(9:end));
    cfg.hw.groups = wide;
    cfg.hw.groups.rakeCombine = format(9,16);
elseif startsWith(variant,'fullRake')
    target = str2double(variant(9:end));
    cfg.hw.groups = wide;
    cfg.hw.rakeFullPrecision = true;
elseif startsWith(variant,'fineSearch')
    target = str2double(variant(11:end));
    cfg.hw.groups = wide;
    cfg.hw.groups.searchEnergy = format(29,16);
elseif strcmp(variant,'pilotF12')
    cfg.hw.groups = wide;
    cfg.hw.groups.pilotH = format(3,12);
end
if startsWith(variant,'accept')
    target = cfg.hw.agcTargetCodePower;
    cfg.hw.groups = finalGroups;
    if strcmp(variant,'acceptFullRake'), cfg.hw.rakeFullPrecision = true; end
elseif strcmp(variant,'only_finalSearchEnergy')
    cfg.hw.groups = wide;
    cfg.hw.groups.searchEnergy = finalGroups.searchEnergy;
end
cfg.hw.agcTargetCodePower = target;
cfg = fixed_hw_config(cfg);
cfg.hw.collectSearchTrace = false;
nativeDir = fullfile('results','r2-review','native');
if isfile(fullfile(nativeDir,['r2_search_kernel.' mexext]))
    addpath(nativeDir);
    cfg.hw.reviewNativeSearch = true;
end
if ~isfolder(outDir), mkdir(outDir); end
file = fullfile(outDir,sprintf('%s_%c_p%02d.mat',variant,caseName,point));
if isfile(file), return; end
scales = cfg.hw.viterbiScale;
if strcmp(variant,'mapping') || startsWith(variant,'accept'), scales = [8 16 32 64]; end
errors = zeros(count,numel(scales));
reliabilityClips = zeros(size(errors));
locks = false(count,1);
delay = zeros(count,2);
h = complex(zeros(count,2));
reciprocal = zeros(count,2);
adc = zeros(count,3,7);
for b = 1:count
    fx_log_reset;
    fx_debug('reset');
    n = fixed_streaming_batch(cfg,b-1,isscalar(scales),adcBypass);
    locks(b) = n.decision(1)>=0.5;
    delay(b,:) = n.decision(2:3);
    h(b,:) = n.h;
    tap = fx_node(n.h,cfg.hw.groups.pilotH,'review.h');
    refDen = sum(abs(n.h).^2);
    if locks(b) && refDen > 0
        inv = fixed_hw_reciprocal(tap);
        old = fx_node(1/refDen,inv.fmt,'review.legacyReciprocal');
        assert(inv.q == n.rakeInvQ && inv.q == old.q, ...
            'Reciprocal mismatch in case %s, point %d, batch %d.',caseName,point,b-1);
        reciprocal(b,:) = [inv.q,old.q];
    end
    if measure && (~startsWith(variant,'accept') || b<=100), adc(b,:,:) = adc_regions(n,cfg); end
    raw = floor(128-n.deinterleavedSoft*scales);
    reliabilityClips(b,:) = sum(raw<0 | raw>255,1);
    if isscalar(scales)
        errors(b) = n.errors;
    else
        codes = reshape(min(max(raw,0),255),384,[]);
        vc = struct('mode','fixed','q',8,'input','quantized','metricWidth',14);
        bits = reshape(vit_decode(codes,vc),numel(n.bits),[]);
        errors(b,:) = sum(bits~=n.bits,1);
    end
    if mod(b,50)==0
        fprintf('%s %c p%02d %d/%d errors %s\n',variant,caseName,point,b,count,mat2str(sum(errors(1:b,:),1)));
    end
end
floatErrors = r1.batchErrors(1:count,point);
save([file '.partial'],'variant','caseName','point','cfg','scales','count','floatErrors', ...
    'errors','reliabilityClips','locks','delay','h','reciprocal','adc','-v7');
movefile([file '.partial'],file);
end

function f = format(I,F)
f = fx_fmt(I+F,F);
f.I = I;
end

function sums = adc_regions(n,cfg)
% Count scalar I/Q components at the input and output of the same VGA step.
warm = cfg.agcWarmupChips*cfg.samplesPerChip;
search = warm+cfg.searcherNc*cfg.searcherM*cfg.samplesPerChip;
prefix = cfg.streamingPrefixChips*cfg.samplesPerChip;
indices = {1:warm,warm+1:search,prefix+1:prefix+cfg.chipsPerBatch*cfg.samplesPerChip};
raw = 2^cfg.hw.groups.adcCode.F*10.^(n.agc.gainDb/20).*n.channel;
codes = 2^cfg.hw.groups.adcCode.F*n.adc;
sums = zeros(3,7);
for r = 1:3
    j = indices{r};
    x = [real(raw(j));imag(raw(j))];
    q = [real(codes(j));imag(codes(j))];
    rounded = floor(x+0.5);
    overloaded = rounded < -16 | rounded > 15;
    linear = ~overloaded;
    sums(r,:) = [numel(x),nnz(overloaded),sum(x.^2),sum((x-q).^2), ...
        nnz(linear),sum(x(linear).^2),sum((x(linear)-q(linear)).^2)];
end
end
