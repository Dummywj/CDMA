function p4_sanity_check(outDir)
% P4 sanity checks:
%   1) Noiseless zero errors for 9600/4800/2400 bit/s with tailBits=true (184/88/40 payload + 8 tail).
%   2) Bit-exact regression check for tailBits=false against commit 7eefae1 reference.
%   3) Per-position bit error profile at AWGN 3.0 dB (3000 frames) for tailBits=true vs false.
if nargin < 1 || isempty(outDir)
    outDir = fullfile(pwd, 'results', 'link-power', 'P4');
end
if ~exist(outDir, 'dir'), mkdir(outDir); end
addpath(fileparts(mfilename('fullpath')));

%% 1. Noiseless zero errors across all three rates (AWGN & quasi-static [2,7])
fprintf('=== 1. Noiseless zero-error check (tailBits=true) ===\n');
rates = [9600, 4800, 2400];
expPay = [184, 88, 40];
for i = 1:numel(rates)
    for mode = {'awgn', 'quasi_static'}
        ov = struct('channelMode', mode{1}, 'trafficRate', rates(i), 'tailBits', true, ...
            'noiseEnabled', false, 'startupFrames', 5, 'measureFrames', 10, ...
            'seed', 20264000 + i, 'runGenie', true);
        if strcmp(mode{1}, 'awgn')
            ov.pathDelays = 2; ov.pathPowers = 1; ov.maxFingers = 1;
        else
            ov.pathDelays = [2; 7]; ov.pathPowers = [1; 0.36];
            ov.staticH = [0.8 + 0.3j, -0.4 + 0.4j];
        end
        cfg = link_config(ov);
        out = link_run(cfg);
        assert(cfg.payloadPerFrame == expPay(i) && cfg.tailBitCount == 8, ...
            'Payload/tail count mismatch for %d bps', rates(i));
        assert(out.trackErrors == 0 && out.genieErrors == 0, ...
            'Noiseless errors at %d bps (%s): track=%d genie=%d', ...
            rates(i), mode{1}, out.trackErrors, out.genieErrors);
        fprintf('  %4d bps %-12s (payload=%3d + 8 tail): track=0/%d, genie=0/%d PASS\n', ...
            rates(i), mode{1}, cfg.payloadPerFrame, out.measuredBits, out.measuredBits);
    end
end

%% 2. Bit-exact regression check for tailBits=false against commit 7eefae1
fprintf('\n=== 2. Bit-exact tailBits=false regression check vs commit 7eefae1 ===\n');
expT = { ...
    [39 19 31 0 18 37 0 6 13 0 21 9 32 38 0 11 0 42 1 14], ...
    [40 3 39 46 0 35 0 0 6 0 27 0 0 2 34 1 0 27 2 0], ...
    [16 0 0 5 0 1 0 1 0 2 0 0 0 12 0 0 0 0 0 2]};
expG = { ...
    [39 45 23 6 19 17 0 2 13 0 20 8 28 37 0 13 0 39 1 16], ...
    [42 3 47 48 0 39 0 0 6 0 27 0 0 2 34 1 0 27 2 0], ...
    [16 0 0 5 0 1 0 1 0 0 0 0 0 12 0 0 0 0 0 1]};
for i = 1:numel(rates)
    cfg = link_config(struct('channelMode', 'quasi_static', 'pathDelays', [2; 7], ...
        'pathPowers', [1; 0.36], 'staticH', [0.35 + 0.1j, -0.2 + 0.15j], ...
        'trafficRate', rates(i), 'tailBits', false, 'EbNoDb', 8, ...
        'startupFrames', 5, 'measureFrames', 20, 'seed', 12345, 'runGenie', true));
    o = link_run(cfg);
    assert(isequal(o.trackFrameErrors.', expT{i}) && isequal(o.genieFrameErrors.', expG{i}), ...
        'Bit-exact mismatch for tailBits=false at %d bps', rates(i));
    fprintf('  %4d bps tailBits=false: trackErr=%d genieErr=%d BIT-EXACT PASS\n', ...
        rates(i), o.trackErrors, o.genieErrors);
end

%% 3. Per-position bit error profile at AWGN 3.0 dB (3000 frames)
fprintf('\n=== 3. Per-position bit error profile at AWGN 3.0 dB (3000 frames) ===\n');
nFrames = 3000;
posCsv = fullfile(outDir, 'p4_pos_profile_3db.csv');
sumCsv = fullfile(outDir, 'p4_pos_profile_summary.csv');
fp = fopen(posCsv, 'w');
fs = fopen(sumCsv, 'w');
fprintf(fp, 'rate_bps,tail_bits,bit_pos,n_payload,track_errs,genie_errs,track_ber,genie_ber\n');
fprintf(fs, 'rate_bps,tail_bits,n_payload,total_track_errs,overall_track_ber,interior_ber,last12_ber,last12_err_frac,first12_err_frac\n');

fprintf('| Rate | Tail | N_pay | Total Err | Overall BER | Interior BER | Last-12 BER | Last-12 Share | First-12 Share |\n');
fprintf('| ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |\n');

plotProfiles = struct();
for i = 1:numel(rates)
    rate = rates(i);
    for tailFlag = [false, true]
        cfg = link_config(struct('channelMode', 'awgn', 'pathDelays', 2, 'pathPowers', 1, ...
            'maxFingers', 1, 'trafficRate', rate, 'tailBits', tailFlag, 'EbNoDb', 3.0, ...
            'pilotFilterMode', 'ma_sym', 'pilotFilterLen', 127, ...
            'startupFrames', 5, 'measureFrames', nFrames, 'seed', 20269321, 'runGenie', true));
        out = link_run(cfg);
        nPay = cfg.payloadPerFrame;
        tPos = out.trackBitPosErrors(:);
        gPos = out.genieBitPosErrors(:);
        for p = 1:nPay
            fprintf(fp, '%d,%d,%d,%d,%d,%d,%.6e,%.6e\n', ...
                rate, double(tailFlag), p, nPay, tPos(p), gPos(p), tPos(p)/nFrames, gPos(p)/nFrames);
        end
        totE = sum(tPos);
        last12E = sum(tPos(end-11:end));
        first12E = sum(tPos(1:12));
        interE = sum(tPos(1:end-12));
        overallBer = totE / (nFrames * nPay);
        interBer = interE / (nFrames * (nPay - 12));
        last12Ber = last12E / (nFrames * 12);
        last12Frac = last12E / max(totE, 1);
        first12Frac = first12E / max(totE, 1);
        fprintf(fs, '%d,%d,%d,%d,%.6e,%.6e,%.6e,%.4f,%.4f\n', ...
            rate, double(tailFlag), nPay, totE, overallBer, interBer, last12Ber, last12Frac, first12Frac);
        fprintf('| %4d | %4d | %3d | %5d | %.3e | %.3e | %.3e | %6.1f%% | %6.1f%% |\n', ...
            rate, double(tailFlag), nPay, totE, overallBer, interBer, last12Ber, ...
            100*last12Frac, 100*first12Frac);
        key = sprintf('r%d_t%d', rate, double(tailFlag));
        plotProfiles.(key) = tPos / nFrames;
    end
end
fclose(fp); fclose(fs);

% Plot 9600/4800/2400 position error profiles at AWGN 3.0 dB
fig = figure('Visible', 'off', 'Position', [100 100 1050 360]);
for i = 1:numel(rates)
    rate = rates(i);
    subplot(1, 3, i);
    yOff = plotProfiles.(sprintf('r%d_t0', rate));
    yOn  = plotProfiles.(sprintf('r%d_t1', rate));
    plot(1:numel(yOff), yOff, '-', 'LineWidth', 1.2, 'DisplayName', 'No tail (trunc)'); hold on;
    plot(1:numel(yOn), yOn, '-', 'LineWidth', 1.5, 'DisplayName', '8 zero tail (term)');
    grid on; xlabel('Payload Bit Position'); ylabel('Per-Position BER');
    title(sprintf('%d bit/s @ AWGN 3.0 dB', rate));
    legend('Location', 'northwest');
end
saveas(fig, fullfile(outDir, 'p4_pos_profile_3db.png'));
close(fig);
fprintf('\nSaved %s, %s, and p4_pos_profile_3db.png\n', posCsv, sumCsv);
end
