function verify_syncrake_integer_timing()
% Check the timing ablation independently at both Finger stages.
root=fileparts(mfilename('fullpath')); addpath(root);
hadCfg=evalin('base',"exist('cfg','var') ~= 0"); previousCfg=[];
if hadCfg, previousCfg=evalin('base','cfg'); end
wasLoaded=bdIsLoaded('syncrake');
cleanup=onCleanup(@() restore_state(hadCfg,previousCfg,wasLoaded));
assignin('base','cfg',struct());
cfg=init_syncrake();
assert(~cfg.shaping && ~cfg.forceIntegerChipTiming);
load_system(fullfile(root,'syncrake.slx'));
init_syncrake(struct('shaping',true,'pathDelays',[2;7.5], ...
    'noiseEnabled',false,'forceIntegerChipTiming',false));
fine=sim('syncrake','StopTime','0');
cfg=init_syncrake(struct('forceIntegerChipTiming',true));
coarse=sim('syncrake','StopTime','0');
assert(isequal(fine.txIQ.Data,coarse.txIQ.Data));
assert(isequal(fine.rxIQ.Data,coarse.rxIQ.Data));
assert(isequal(fine.rxMatched.Data,coarse.rxMatched.Data));
assert(isequal(fine.syncMeta.Data,coarse.syncMeta.Data));
assert(isequal(coarse.txPayload.Data,coarse.rxPayload.Data));
meta=coarse.syncMeta.Data(:); rx=coarse.rxMatched.Data(:);
assert(isequal(meta(2:3),[8;30]));
tau=round(meta(2:3)/4)*4;
assert(isequal(tau,[8;32]));
ref=cfg.pilotAmplitude*cfg.pn;
h=zeros(2,1); z=zeros(1536,2);
for k=1:2
    sampled=rx(tau(k)+1:4:tau(k)+4*cfg.chipsPerBatch);
    h(k)=sum(sampled.*conj(ref))/sum(abs(ref).^2);
    despread=sampled.*conj(cfg.pn);
    z(:,k)=(cfg.trafficWalsh.'*reshape(despread,64,[])).'/(64*cfg.trafficAmplitude);
end
soft=real(z*conj(h)/sum(abs(h).^2));
assert(max(abs(h-coarse.hEstimate.Data(:)))<1e-12);
assert(max(abs(soft-coarse.rakeSoft.Data(:)))<1e-12);
assert(norm(h-fine.hEstimate.Data(:))>0.05);
init_syncrake(struct('shaping',false,'pathDelays',[2;7], ...
    'forceIntegerChipTiming',false,'noiseEnabled',true,'EbNoDb',2));
original=sim('syncrake','StopTime','0');
init_syncrake(struct('forceIntegerChipTiming',true));
originalForced=sim('syncrake','StopTime','0');
assert(isequal(original.rakeSoft.Data,originalForced.rakeSoft.Data));
assert(isequal(original.hEstimate.Data,originalForced.hEstimate.Data));
assert(isequal(original.rxPayload.Data,originalForced.rxPayload.Data));
fprintf('Integer-chip timing checks passed: Searcher [8 30] unchanged, Fingers [8 32], both stages match independent calculation, original mode bit-exact.\n');
end

function restore_state(hadCfg,previousCfg,wasLoaded)
if ~wasLoaded && bdIsLoaded('syncrake'), close_system('syncrake',0); end
if hadCfg, assignin('base','cfg',previousCfg); else, evalin('base','clear cfg'); end
end
