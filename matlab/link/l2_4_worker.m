function l2_4_worker(jobId, outDir)
% Execute a single L2.4 AGC robustness job and save results + AGC trace.
if nargin < 2 || isempty(outDir)
    outDir = fullfile(pwd, 'results', 'link-realism', 'L2', 'l2_4_jobs');
end
if ~exist(outDir, 'dir'), mkdir(outDir); end

jobs = l2_4_plan();
assert(jobId >= 1 && jobId <= numel(jobs), 'Invalid jobId %d', jobId);
job = jobs(jobId);

ov = job.overrides;

% Attach power profile function (applied equally to signal and noise before AGC)
if strcmp(job.profile, 'step')
    % 0 dB for t < 20 s, +10 dB for 20 <= t < 40 s, back to 0 dB (-10 dB step) for t >= 40 s
    ov.powerProfileFn = @(t) 10.0 * double(t >= 20.0 & t < 40.0);
else
    % Slow log-normal shadowing: AR(1) Gaussian in dB, sigma = 6 dB, tau = 2.0 s
    dt = 0.02; % 20 ms grid
    tGrid = (0:dt:65).';
    tauSec = 2.0;
    sigmaDb = 6.0;
    rho = exp(-dt / tauSec);
    sStream = RandStream('mt19937ar', 'Seed', 20265999);
    w = randn(sStream, numel(tGrid), 1);
    sDb = zeros(size(tGrid));
    sDb(1) = sigmaDb * w(1);
    for n = 2:numel(tGrid)
        sDb(n) = rho * sDb(n-1) + sigmaDb * sqrt(1 - rho^2) * w(n);
    end
    sDb = sDb - mean(sDb);
    % Keep startup (t < 0.1 s) at 0 dB so frozen-AGC reference settles at nominal power
    sDb(tGrid < 0.12) = 0;
    ov.powerProfileFn = @(t) interp1(tGrid, sDb, min(max(t, 0), tGrid(end)), 'linear');
end

% Optional 5-bit uniform symmetric I/Q ADC hook (full scale = 3.0 * sigma_per_rail)
if strcmp(job.adcMode, '5bit')
    fs = 3.0 * sqrt(1.0 / 2); % agcTargetPower = 1.0 -> per-rail RMS = 1/sqrt(2)
    ov.adcHook = @(x) quant_5bit(x, fs);
end

cfg = link_config(ov);
out = link_run(cfg);

trackStats = link_stats(out.trackFrameErrors, cfg.payloadPerFrame, cfg.frameSeconds, job.blockSec, 2000, job.seed + 1);
genieStats = link_stats(out.genieFrameErrors, cfg.payloadPerFrame, cfg.frameSeconds, job.blockSec, 2000, job.seed + 1);

% Measure AGC recovery time for deterministic +10 dB (t=20 s) and -10 dB (t=40 s) steps
blkDur = cfg.agcBlockSamples / (cfg.chipRate * cfg.samplesPerChip); % 0.20833 ms
tBlk = ((0:numel(out.agcGainBlocksDb)-1).' + 0.5) * blkDur;
recUpMs = NaN;
recDownMs = NaN;
if strcmp(job.profile, 'step') && ~job.agcFrozen
    % Steady-state baseline gain just before t = 20 s (15..19.9 s)
    gBase = median(out.agcGainBlocksDb(tBlk >= 15 & tBlk < 19.9));
    % After +10 dB step at t = 20 s, target gain = gBase - 10 dB (within +/- 0.5 dB)
    idxUp = find(tBlk >= 20.0 & tBlk < 25.0);
    settledUp = find(abs(out.agcGainBlocksDb(idxUp) - (gBase - 10.0)) <= 0.5, 1, 'first');
    if ~isempty(settledUp)
        recUpMs = (tBlk(idxUp(settledUp)) - 20.0) * 1e3;
    end
    % After -10 dB step at t = 40 s, target gain = gBase (within +/- 0.5 dB)
    idxDn = find(tBlk >= 40.0 & tBlk < 45.0);
    settledDn = find(abs(out.agcGainBlocksDb(idxDn) - gBase) <= 0.5, 1, 'first');
    if ~isempty(settledDn)
        recDownMs = (tBlk(idxDn(settledDn)) - 40.0) * 1e3;
    end
end

res = struct();
res.job = job;
res.trackStats = trackStats;
res.genieStats = genieStats;
res.recUpMs = recUpMs;
res.recDownMs = recDownMs;
res.fingerExactFrac = out.fingerExactFrac;
res.reassignmentCount = out.reassignmentCount;
res.elapsedSeconds = out.elapsedSeconds;
% Downsample AGC and power traces to 20 ms (1 sample per frame) + fine window around 20 s & 40 s
nBlkPerFrame = cfg.samplesPerFrame / cfg.agcBlockSamples;
res.tFrame = ((0:floor(numel(tBlk)/nBlkPerFrame)-1).' + 0.5) * cfg.frameSeconds;
res.agcFrameDb = out.agcGainBlocksDb(1:nBlkPerFrame:end);
res.pwrFrameDb = out.powerProfileBlocksDb(1:nBlkPerFrame:end);
if strcmp(job.profile, 'step')
    winUp = (tBlk >= 19.99 & tBlk <= 20.03);
    winDn = (tBlk >= 39.99 & tBlk <= 40.03);
    res.tUp = tBlk(winUp); res.agcUpDb = out.agcGainBlocksDb(winUp); res.pwrUpDb = out.powerProfileBlocksDb(winUp);
    res.tDn = tBlk(winDn); res.agcDnDb = out.agcGainBlocksDb(winDn); res.pwrDnDb = out.powerProfileBlocksDb(winDn);
end

saveFile = fullfile(outDir, sprintf('job_%03d.mat', jobId));
save(saveFile, 'res');
fprintf('[L2.4 %02d/%02d] %-8s %-9s adc=%-5s frozen=%d track=%.3e (FER=%.3e) recUp=%.2fms recDn=%.2fms (%.1fs)\n', ...
    jobId, numel(jobs), job.channelMode, job.profile, job.adcMode, job.agcFrozen, ...
    trackStats.ber, trackStats.fer, recUpMs, recDownMs, out.elapsedSeconds);
end

function y = quant_5bit(x, fs)
% Symmetric 5-bit uniform mid-rise quantizer on [-fs, +fs] per I/Q rail (32 levels).
step = 2 * fs / 32;
xr = min(max(real(x), -fs), fs);
xi = min(max(imag(x), -fs), fs);
qr = (floor(xr / step) + 0.5) * step;
qi = (floor(xi / step) + 0.5) * step;
qr = min(max(qr, -fs + step/2), fs - step/2);
qi = min(max(qi, -fs + step/2), fs - step/2);
y = complex(qr, qi);
end
