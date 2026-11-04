function report = verify_syncrake_shaping()
% Verify the optional IS-95 waveform through the generated Simulink model.
root = fileparts(mfilename('fullpath'));
addpath(root);
hadCfg = evalin('base',"exist('cfg','var') ~= 0");
previousCfg = [];
if hadCfg, previousCfg = evalin('base','cfg'); end
wasLoaded = bdIsLoaded('syncrake');
cleanup = onCleanup(@() restore_state(hadCfg,previousCfg,wasLoaded)); %#ok<NASGU>
assignin('base','cfg',struct());
cfg = init_syncrake();
assert(~cfg.shaping && cfg.samplesPerChip==1, 'Original mode must be the default.');
modelFile = fullfile(root,'syncrake.slx');
if ~isfile(modelFile), build_syncrake(); end
load_system(modelFile);

% The same saved model must compile both modes without rebuilding it.
report.integer = noiseless_case([2;7],2);
report.fractional = noiseless_case([2;7.5],2);
assert(isequal(report.fractional.delays,[8;30]), ...
    'Fractional path metadata must use quarter-chip sample units.');
assert(isequal(mod(report.fractional.delays,4),[0;2]));
report.otherPhases = noiseless_case([2.25;7.75],2);
assert(isequal(mod(report.otherPhases.delays,4),[1;3]));

% Isolated complex impulses check I/Q filtering, delay and the final Tx tail.
cfg = init_syncrake(struct('shaping',true,'noiseEnabled',false, ...
    'pathDelays',0,'pathGains',1));
h = cfg.matchFilterTaps(:);
assert(numel(h)==48 && abs(sum(abs(h).^2)-1)<1e-12);
assert(isequal(h,flipud(h)) && cfg.matchFilterGroupDelay==47);
for chip = [1 cfg.chipsPerBatch]
    chips = complex(zeros(cfg.chipsPerBatch,1));
    chips(chip) = 1+2j;
    tx = syncrake_step('IQSpread',chips./cfg.pn);
    stuffed = complex(zeros(cfg.chipsPerBatch*4,1));
    stuffed(1:4:end) = chips;
    referenceTx = complex(conv(real(stuffed),h),conv(imag(stuffed),h));
    assert(max(abs(tx-referenceTx))<1e-12, 'I/Q shaping or the Tx tail is wrong.');
    rx = syncrake_step('TwoPathAWGN',[tx;0]);
    rawMatched = conv(rx,h);
    [~,peak] = max(abs(rawMatched));
    assert(peak-1 == (chip-1)*4+47, 'The cascade peak must be delayed by 47 samples.');
    matched = syncrake_step('MatchFilter',rx);
    [~,alignedPeak] = max(abs(matched));
    assert(alignedPeak == (chip-1)*4+1, 'Group-delay compensation is wrong.');
    assert(abs(matched(alignedPeak)/(1+2j)-1)<1e-12, ...
        'Unit-energy shaping must preserve the desired chip amplitude.');
end
report.groupDelaySamples = 47;
fprintf('Impulse checks passed: Tx/Rx peak delay = 47 samples; I/Q and final-chip tail preserved.\n');

% Use a single path to separate desired amplitude, residual ISI and noise.
% The second run uses a different sampling phase but identical source bits.
original = calibration_case(false,2);
shaped = calibration_case(true,2.5);
report.noise = struct('expected',original.expectedVariance, ...
    'original',original.variance,'shaped',shaped.variance, ...
    'allPhases',shaped.phaseVariances);
report.amplitude = struct('original',original.amplitude,'shaped',shaped.amplitude);
assert(abs(original.variance/original.expectedVariance-1)<0.03);
assert(abs(shaped.variance/shaped.expectedVariance-1)<0.03);
assert(abs(shaped.variance/original.variance-1)<0.03, ...
    'MF and decimation must preserve the original chip-domain noise variance.');
assert(all(abs(shaped.phaseVariances/original.expectedVariance-1)<0.03), ...
    'Noise variance must be calibrated at every Finger phase.');
assert(abs(shaped.amplitude/original.amplitude-1)<0.03, ...
    'MF desired-signal amplitude must agree with the original mode.');
fprintf('Noise calibration at Eb/N0 = 2 dB: expected %.6f, original %.6f, shaped %.6f (difference %.3f%%).\n', ...
    original.expectedVariance,original.variance,shaped.variance, ...
    100*abs(shaped.variance/original.variance-1));
fprintf('Post-MF noise variance by phase [0 1 2 3]: [%.6f %.6f %.6f %.6f].\n',shaped.phaseVariances);
fprintf('Desired chip amplitude: original %.9f%+.9fj, shaped %.9f%+.9fj (difference %.3f%%).\n', ...
    real(original.amplitude),imag(original.amplitude),real(shaped.amplitude), ...
    imag(shaped.amplitude),100*abs(shaped.amplitude/original.amplitude-1));
q = conv(h,h);
chipPulse = q(48+4*(-11:11));
chipPulse(12) = 0;
report.isi = struct('rms',shaped.residualRms,'max',shaped.residualMax, ...
    'pulsePowerDb',10*log10(sum(abs(chipPulse).^2)));
fprintf('Noiseless residual chip error (ISI): RMS %.9f, max %.9f; pulse ISI power %.3f dB.\n', ...
    report.isi.rms,report.isi.max,report.isi.pulsePowerDb);

% Restore the original mode in the same model and verify its identity MF.
cfg = init_syncrake(struct('shaping',false,'pathDelays',[2;7], ...
    'pathGains',[1;0.6*exp(1j*0.35)],'noiseEnabled',false));
out = sim('syncrake','StopTime','0');
assert(isequal(out.txPayload.Data,out.rxPayload.Data));
assert(isequal(out.rxIQ.Data,out.rxMatched.Data));
assert(numel(out.txIQ.Data)==cfg.chipsPerBatch && numel(out.rxIQ.Data)==cfg.rxChips);
fprintf('Shaped verification passed: noiseless integer/fractional paths, all Finger phases, 47-sample delay, noise/amplitude and mode switching.\n');
end

function result = noiseless_case(delays,numBatches)
cfg = init_syncrake(struct('shaping',true,'pathDelays',delays, ...
    'pathGains',[1;0.6*exp(1j*0.35)],'noiseEnabled',false));
out = sim('syncrake','StopTime',sprintf('%.12g',(numBatches-1)*cfg.batchSeconds));
errors = nnz(out.txPayload.Data ~= out.rxPayload.Data);
assert(errors==0 && numel(out.txPayload.Data)==768*numBatches, ...
    'Noiseless shaped Simulink round trip failed.');
meta = log_columns(out.syncMeta,6);
assert(all(meta(1,:)==1),'Shaped Searcher failed to lock.');
assert(isequal(meta(2:3,:),repmat(sort(cfg.pathDelaySamples),1,numBatches)), ...
    'Searcher must recover the configured quarter-chip delays.');
h = log_columns(out.hEstimate,2);
assert(max(abs(h-cfg.pathGains),[],'all')<0.1, ...
    'Shaping changed the pilot estimate beyond the existing tolerance.');
assert(numel(out.txIQ.Data)==cfg.txSamples*numBatches);
assert(numel(out.rxIQ.Data)==cfg.channelSamples*numBatches);
assert(numel(out.rxMatched.Data)==cfg.rxSamples*numBatches);
result = struct('errors',errors,'bits',768*numBatches,'delays',meta(2:3,1));
fprintf('Noiseless Simulink paths [%.2f %.2f] chips: %d/%d bit errors, Searcher [%d %d] quarter-chip samples.\n', ...
    delays,errors,result.bits,result.delays);
end

function result = calibration_case(shaping,delay)
cfg = init_syncrake(struct('shaping',shaping,'pathDelays',delay,'pathGains',1, ...
    'noiseEnabled',false,'EbNoDb',2,'noiseSeedOffset',0));
clean = sim('syncrake','StopTime','0');
cfg.noiseEnabled = true;
assignin('base','cfg',cfg);
noisy = sim('syncrake','StopTime','0');
% Reconstruct the chip-rate reference independently of Tx pulse shaping.
traffic = syncrake_step('TrafficWalsh',syncrake_step('Interleave', ...
    syncrake_step('ConvEncode',clean.txPayload.Data(:))));
sync = syncrake_step('SyncWalsh',syncrake_step('SyncRepeatInterleave', ...
    syncrake_step('SyncEncode',syncrake_step('SyncSource',0))));
chips = (traffic+sync+cfg.pilotAmplitude).*cfg.pn;
rx = clean.rxMatched.Data(:);
noise = noisy.rxMatched.Data(:)-rx;
indices = cfg.pathDelaySamples+1:cfg.samplesPerChip: ...
    cfg.pathDelaySamples+cfg.chipsPerBatch*cfg.samplesPerChip;
sampled = rx(indices);
result.amplitude = (chips'*sampled)/(chips'*chips);
result.residualRms = sqrt(mean(abs(sampled-chips).^2));
result.residualMax = max(abs(sampled-chips));
result.variance = mean(abs(noise(indices)).^2);
result.expectedVariance = cfg.trafficAmplitude^2*cfg.chipRate/(192/0.02)/10^(cfg.EbNoDb/10);
result.phaseVariances = zeros(1,cfg.samplesPerChip);
for phase = 0:cfg.samplesPerChip-1
    indices = phase+1:cfg.samplesPerChip:phase+cfg.chipsPerBatch*cfg.samplesPerChip;
    result.phaseVariances(phase+1) = mean(abs(noise(indices)).^2);
end
end

function data = log_columns(log,width)
% IsTimeFirst also disambiguates two batches of a two-element H vector.
if log.IsTimeFirst
    data = reshape(log.Data,numel(log.Time),width).';
else
    data = reshape(log.Data,width,numel(log.Time));
end
assert(size(data,1)==width);
end

function restore_state(hadCfg,previousCfg,wasLoaded)
if ~wasLoaded && bdIsLoaded('syncrake'), bdclose('syncrake'); end
if hadCfg
    assignin('base','cfg',previousCfg);
else
    evalin('base','clear cfg');
end
end
