function results = run_syncrake(numBatches, ebnoGrid)
% Run the synchronization and two-path Rake model and save BER measurements.
% Usage: addpath('matlab/syncrake'); results = run_syncrake();
if nargin < 1, numBatches = 100; end
if nargin < 2, ebnoGrid = -4:0.5:6; end
validateattributes(numBatches, {'numeric'}, {'scalar','integer','positive','finite'});
validateattributes(ebnoGrid, {'numeric'}, {'vector','real','finite','nonempty'});
assert(all(diff(ebnoGrid(:))>0),'Eb/N0 points must be strictly increasing.');
root = fileparts(mfilename('fullpath'));
addpath(root);
resultDir = fullfile(fileparts(fileparts(root)),'results','syncrake');
if ~exist(resultDir,'dir'), mkdir(resultDir); end
assignin('base','cfg',struct());
cfg = init_syncrake(struct('streaming',false));
modelFile = fullfile(root,'syncrake.slx');
if ~isfile(modelFile), build_syncrake(); end
load_system(modelFile);
logs = find_system('syncrake','SearchDepth',1,'BlockType','ToWorkspace');
previous = get_param(logs,'Commented');
originalDirty = get_param('syncrake','Dirty');
cleanup = onCleanup(@() restore_logs(logs,previous,originalDirty)); %#ok<NASGU>
for k=1:numel(logs), set_param(logs{k},'Commented','off'); end

% Noiseless end-to-end and path/synchronization checks.
cfg.noiseEnabled = false;
assignin('base','cfg',cfg);
clean = sim('syncrake','StopTime','0');
assert(isequal(clean.txPayload.Data,clean.rxPayload.Data), ...
    'Noiseless two-path Rake round trip failed.');
assert(numel(clean.txPayload.Data)==768);
syncClean = squeeze(clean.syncMeta.Data);
validation.noiselessBits = numel(clean.txPayload.Data);
validation.noiselessErrors = nnz(clean.txPayload.Data ~= clean.rxPayload.Data);
validation.noiselessSyncLock = syncClean(1);
validation.detectedDelays = syncClean(2:3).';
assert(validation.noiselessErrors==0 && validation.noiselessSyncLock==1, ...
    'Noiseless synchronization validation failed.');

% Independent noise variance and repeatability check at 2 dB.
cfg.noiseEnabled = false;
assignin('base','cfg',cfg);
clean = sim('syncrake','StopTime','0');
cfg.noiseEnabled = true; cfg.EbNoDb = 2;
assignin('base','cfg',cfg);
diagnostic = sim('syncrake','StopTime','0');
repeat = sim('syncrake','StopTime','0');
assert(isequal(diagnostic.rxIQ.Data,repeat.rxIQ.Data), ...
    'Two-path AWGN reproducibility failed.');
n = diagnostic.rxIQ.Data-clean.rxIQ.Data;
expectedVariance = cfg.trafficAmplitude^2*cfg.chipRate/(192/0.02) / ...
    10^(cfg.EbNoDb/10);
measuredVariance = mean(abs(n(:)).^2);
assert(abs(measuredVariance/expectedVariance-1)<0.03, ...
    'Two-path AWGN variance check failed.');
fprintf('Diagnostic checks passed; noise variance measured %.6g, expected %.6g.\n', ...
    measuredVariance,expectedVariance);
clear clean repeat n;

% Keep payload and synchronization logs during the sweep.
for k=1:numel(logs)
    name = get_param(logs{k},'VariableName');
    if ~ismember(name,{'txPayload','rxPayload','syncMeta'})
        set_param(logs{k},'Commented','on');
    end
end
stopTime = sprintf('%.12g',(numBatches-1)*cfg.batchSeconds);
ebno = ebnoGrid(:).';
rows = zeros(numel(ebno),7);
elapsedSeconds = zeros(numel(ebno),1);
% Each Eb/N0 point uses its own block of noise seeds, so points are
% statistically independent instead of reusing one scaled noise realization.
seedStride = 100000;
assert(numBatches <= seedStride, 'numBatches must not exceed the noise seed stride.');
for k=1:numel(ebno)
    cfg.noiseEnabled = true;
    cfg.EbNoDb = ebno(k);
    cfg.noiseSeedOffset = k*seedStride;
    assignin('base','cfg',cfg);
    timer = tic;
    out = sim('syncrake','StopTime',stopTime);
    tx = out.txPayload.Data;
    rx = out.rxPayload.Data;
    assert(isequal(size(tx),size(rx)) && numel(tx)==numBatches*768);
    bitErrors = nnz(tx ~= rx);
    syncData = squeeze(out.syncMeta.Data);
    if size(syncData,1) ~= 6, syncData = syncData.'; end
    locks = syncData(1,:);
    lockCount = nnz(locks >= 0.5);
    rows(k,:) = [ebno(k),bitErrors,numel(tx),bitErrors/numel(tx), ...
        lockCount,numBatches,lockCount/numBatches];
    elapsedSeconds(k)=toc(timer);
    fprintf('[%d/%d] Eb/N0=%5g dB: BER=%.7g (%d/%d), sync=%.3f, %.1f s\n', ...
        k,numel(ebno),rows(k,1),rows(k,4),rows(k,2),rows(k,3), ...
        rows(k,7),elapsedSeconds(k));
    results = array2table(rows(1:k,:), 'VariableNames', ...
        {'EbNo_dB','BitErrors','Bits','BER','SyncLocks','Batches','SyncLockRate'});
    writetable(results,fullfile(resultDir,'ber.csv'));
    clear out tx rx syncData locks;
end
cfg.noiseEnabled = true; cfg.EbNoDb = 2; cfg.noiseSeedOffset = 0;
assignin('base','cfg',cfg);
save(fullfile(resultDir,'diagnostic.mat'),'diagnostic','cfg', ...
    'measuredVariance','expectedVariance','results','elapsedSeconds','validation');
plot_syncrake_ber(results,resultDir);
fprintf('Completed %d measured Eb/N0 points; results saved to %s\n', ...
    numel(ebnoGrid),resultDir);
end

function restore_logs(logs,previous,originalDirty)
if bdIsLoaded('syncrake')
    for k=1:numel(logs), set_param(logs{k},'Commented',previous{k}); end
    set_param('syncrake','Dirty',originalDirty);
end
end
