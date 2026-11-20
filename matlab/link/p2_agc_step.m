function p2_agc_step(outDir)
% P2 AGC ablation: continuous vs frozen AGC with float vs 5-bit ADC under a
% +/-10 dB received-power step (t=20s: +10 dB, t=40s: -10 dB, Eb/N0 unchanged).
% Tested in single-path AWGN (2 dB) and static 2-path [2,7] (2 dB, |h|^2=[0.735,0.265]).
if nargin < 1 || isempty(outDir)
    outDir = fullfile(pwd, 'results', 'link-power', 'P2');
end
if ~exist(outDir, 'dir'), mkdir(outDir); end

stepFn = @(tSec) 10.0 * double(tSec >= 20.0 & tSec < 40.0);
adc5 = @(x) quantize_iq_5bit(x);

cases = {
    'awgn',         2.0, 2,      1,         [],                                            1;
    'qs_static_2_7',2.0, [2; 7], [1; 0.36], [sqrt(1/1.36), sqrt(0.36/1.36)*exp(1j*0.7)],   2;
};

[~, host] = system('hostname');
host = strtrim(host);

csvFile = fullfile(outDir, 'p2_agc_ablation.csv');
fid = fopen(csvFile, 'w');
fprintf(fid, 'channel,ebno_db,adc_mode,agc_mode,track_ber,track_ci_lo,track_ci_hi,track_fer,recov_up_ms,recov_dn_ms,host\n');

fprintf('\n=== P2 AGC Ablation (+/-10 dB Step, IS-98 Ratios, L=127, 3000 frames) ===\n');
fprintf('| Channel | ADC | AGC | Track BER [95%% CI] | Track FER | +10 dB Recov | -10 dB Recov |\n');
fprintf('| --- | --- | --- | --- | ---: | ---: | ---: |\n');

for ci = 1:size(cases, 1)
    chLabel = cases{ci, 1}; snr = cases{ci, 2};
    dly = cases{ci, 3}; pwr = cases{ci, 4}; stH = cases{ci, 5}; maxF = cases{ci, 6};
    chMode = 'awgn';
    if ~isempty(stH), chMode = 'quasi_static'; end
    for adcIdx = 1:2
        if adcIdx == 1, adcLbl = 'float'; hook = [];
        else, adcLbl = '5-bit'; hook = adc5; end
        for frz = [false, true]
            agcLbl = 'Continuous'; if frz, agcLbl = 'Frozen'; end
            ov = struct('channelMode', chMode, 'pathDelays', dly, 'pathPowers', pwr, ...
                'staticH', stH, 'maxFingers', maxF, 'EbNoDb', snr, ...
                'pilotFilterMode', 'ma_sym', 'pilotFilterLen', 127, ...
                'startupFrames', 5, 'measureFrames', 3000, 'seed', 20278000 + ci*100, ...
                'agcMinGainDb', -48, 'agcMaxGainDb', 48, ...
                'freezeAgcAfterStartup', frz, 'powerProfileFn', stepFn, 'adcHook', hook, ...
                'runGenie', false, 'runFrozenH', false, 'runNormMrc', false);
            cfg = link_config(ov);
            out = link_run(cfg);
            st = link_stats(out.trackFrameErrors, cfg.payloadPerFrame, cfg.frameSeconds, 1.0, 2000, 20278900 + ci);

            recUp = NaN; recDn = NaN;
            if ~frz
                blkMs = 1000 * cfg.agcBlockSamples / (cfg.chipRate * cfg.samplesPerChip);
                g = out.agcGainBlocksDb;
                p = out.powerProfileBlocksDb;
                tBlk = ((0:numel(g)-1).' + 0.5) * blkMs / 1000;
                nomGain = median(g(tBlk >= 1.0 & tBlk < 19.0));
                iUp = find(tBlk >= 20.0, 1, 'first');
                sUp = find(abs(g(iUp:end) - (nomGain - 10.0)) <= 0.5, 1, 'first');
                if ~isempty(sUp), recUp = (sUp - 1) * blkMs; end
                iDn = find(tBlk >= 40.0, 1, 'first');
                sDn = find(abs(g(iDn:end) - nomGain) <= 0.5, 1, 'first');
                if ~isempty(sDn), recDn = (sDn - 1) * blkMs; end
            end

            fprintf(fid, '%s,%.1f,%s,%s,%.6e,%.6e,%.6e,%.6e,%.2f,%.2f,%s\n', ...
                chLabel, snr, adcLbl, agcLbl, st.ber, st.berCi(1), st.berCi(2), st.fer, recUp, recDn, host);
            fprintf('| %s | %s | %s | %.3e [%.3e, %.3e] | %.3e | %.2f ms | %.2f ms |\n', ...
                chLabel, adcLbl, agcLbl, st.ber, st.berCi(1), st.berCi(2), st.fer, recUp, recDn);
        end
    end
end
fclose(fid);
fprintf('Saved %s\n', csvFile);
end

function y = quantize_iq_5bit(x)
% 5-bit symmetric uniform mid-rise I/Q quantizer, full scale +/-3*sigma (FS = 3/sqrt(2)).
fs = 3.0 / sqrt(2);
delta = (2 * fs) / 32;
qRe = (floor(min(max(real(x), -fs), fs - eps) / delta) + 0.5) * delta;
qIm = (floor(min(max(imag(x), -fs), fs - eps) / delta) + 0.5) * delta;
y = complex(qRe, qIm);
end
