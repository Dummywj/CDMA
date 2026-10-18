function verify_syncrake()
% Verify the synchronization, channel-estimation and Rake interfaces.
root = fileparts(mfilename('fullpath'));
addpath(root);
clear cfg;
cfg = init_syncrake();
modelFile = fullfile(root,'syncrake.slx');
if ~isfile(modelFile), build_syncrake(); end
load_system(modelFile);
cfg.noiseEnabled = false;
assignin('base','cfg',cfg);
clean = sim('syncrake','StopTime','0');
assert(isequal(clean.txPayload.Data,clean.rxPayload.Data), ...
    'Noiseless payload mismatch.');
meta = squeeze(clean.syncMeta.Data);
assert(meta(1)==1 && isequal(round(meta(2:3).'),cfg.pathDelays), ...
    'Searcher did not recover the configured delays.');
h = clean.hEstimate.Data(:);
assert(max(abs(h-cfg.pathGains)) < 0.1, ...
    'Pilot channel estimate is outside the expected tolerance.');

cfg.noiseEnabled = true; cfg.EbNoDb = 2;
assignin('base','cfg',cfg);
first = sim('syncrake','StopTime','0');
second = sim('syncrake','StopTime','0');
assert(isequal(first.rxIQ.Data,second.rxIQ.Data), ...
    'Noise sequence is not reproducible.');
fprintf('Synchronization, path delays, pilot H estimation and noiseless Rake checks passed.\n');
bdclose('syncrake');
end
