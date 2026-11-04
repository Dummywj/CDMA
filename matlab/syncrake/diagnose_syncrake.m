function report = diagnose_syncrake(numBatches, ebnoPoints)
% Separate Searcher, pilot H estimation and Rake combining losses offline.
% Replays the model stages from syncrake_step with the same seeds as
% run_syncrake, then re-decodes each batch with genie delays and/or genie H.
% Usage: addpath('matlab/syncrake'); diagnose_syncrake(100, [2 3 3.75 4 5 6]);
if nargin < 1, numBatches = 100; end
if nargin < 2, ebnoPoints = [2 3 3.75 4 5 6]; end
root = fileparts(mfilename('fullpath'));
addpath(root);
resultDir = fullfile(fileparts(fileparts(root)),'results','syncrake');
assignin('base','cfg',struct());
cfg = init_syncrake();
sweepGrid = -4:0.25:6;    % run_syncrake grid; defines the noise seed offset
seedStride = 100000;
variants = {'Actual','TrueDelayEstH','TrueDelayTrueH','TrueFirstFinger'};
rows = [];
hRows = [];
for p = 1:numel(ebnoPoints)
    k = find(abs(sweepGrid-ebnoPoints(p)) < 1e-9, 1);
    assert(~isempty(k), 'Eb/N0 point must be on the run_syncrake grid.');
    cfg.noiseEnabled = true;
    cfg.EbNoDb = ebnoPoints(p);
    cfg.noiseSeedOffset = k*seedStride;
    assignin('base','cfg',cfg);
    errors = zeros(numBatches,numel(variants));
    wrongDelay = 0;
    for b = 1:numBatches
        t = (b-1)*cfg.batchSeconds;
        txBits = syncrake_step('TrafficSource',t);
        rx = receive(cfg,t,txBits);
        ss = syncrake_step('SyncSearch',syncrake_step('MatchFilter',rx));
        meta = real(ss(cfg.rxChips+1:end));
        wrongDelay = wrongDelay + any(round(meta(2:3)) ~= cfg.pathDelays);
        pe = syncrake_step('PilotEstimate',ss);
        genieMeta = [1; cfg.pathDelays; meta(4:6)];
        peTrue = syncrake_step('PilotEstimate',[ss(1:cfg.rxChips); genieMeta]);
        hEst = peTrue(end-1:end);
        base = peTrue(1:end-2);
        inputs = {pe, peTrue, [base; cfg.pathGains], [base; cfg.pathGains(1); 0]};
        for v = 1:numel(variants)
            errors(b,v) = nnz(decode(inputs{v}) ~= txBits);
        end
        hRows(end+1,:) = [ebnoPoints(p), b, real(hEst.'), imag(hEst.'), ...
            abs(hEst.'-cfg.pathGains.')]; %#ok<AGROW>
    end
    ber = sum(errors)/(768*numBatches);
    rows(end+1,:) = [ebnoPoints(p), ber, wrongDelay/numBatches]; %#ok<AGROW>
    fprintf('Eb/N0=%5.2f dB  actual %.3g | trueDelay+estH %.3g | trueDelay+trueH %.3g | firstFinger %.3g | wrongDelay %.2f\n', ...
        ebnoPoints(p), ber, wrongDelay/numBatches);
end
report = array2table(rows,'VariableNames',[{'EbNo_dB'},strcat('BER_',variants),{'WrongDelayRate'}]);
writetable(report,fullfile(resultDir,'diagnose_ber.csv'));
hTable = array2table(hRows,'VariableNames',{'EbNo_dB','Batch','Re_h0','Re_h1', ...
    'Im_h0','Im_h1','AbsErr_h0','AbsErr_h1'});

% Expected pilot-estimate noise std: noise variance / (N * pilot power).
variance = @(e) cfg.trafficAmplitude^2*cfg.chipRate/(192/0.02)./10.^(e/10);
hStats = groupsummary(hTable,'EbNo_dB',{'mean','max'},{'AbsErr_h0','AbsErr_h1'});
hStats.ExpectedNoiseStd = sqrt(variance(hStats.EbNo_dB)/(cfg.chipsPerBatch*cfg.pilotAmplitude^2));
disp(hStats);
writetable(hStats,fullfile(resultDir,'diagnose_hhat_summary.csv'));
end

function rx = receive(cfg,t,txBits)
traffic = syncrake_step('TrafficWalsh',syncrake_step('Interleave', ...
    syncrake_step('ConvEncode',syncrake_step('FramePack',txBits))));
sync = syncrake_step('SyncWalsh',syncrake_step('SyncRepeatInterleave', ...
    syncrake_step('SyncEncode',syncrake_step('SyncSource',t))));
pilot = syncrake_step('PilotWalsh',cfg.pilotAmplitude);
tx = syncrake_step('IQSpread',traffic+sync+pilot);
rx = syncrake_step('TwoPathAWGN',[tx; t]);
end

function bits = decode(pe)
bits = syncrake_step('Viterbi',syncrake_step('Deinterleave', ...
    syncrake_step('RakeTraffic',pe)));
end
