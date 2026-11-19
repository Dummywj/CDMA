function jobs = l2_4_plan()
% Return the L2.4 AGC large-scale power-change job list:
%   2 channels (AWGN 2 dB, Rayleigh 30 km/h 6 dB)
%   x 2 profiles (deterministic +10/-10 dB step, log-normal shadowing sigma=6 dB, tau=2 s)
%   x 2 AGC modes (continuous, frozen after startup)
%   x 2 ADC modes (float identity, 5-bit uniform I/Q quantizer)
%   = 16 jobs (60 s = 3000 frames each).
jobs = struct('id', {}, 'channelMode', {}, 'profile', {}, 'agcFrozen', {}, ...
    'adcMode', {}, 'EbNoDb', {}, 'measureFrames', {}, 'blockSec', {}, ...
    'seed', {}, 'overrides', {});
idx = 0;

channels = {'awgn', 'rayleigh'};
ebnos    = [2.0, 6.0];
profiles = {'step', 'shadowing'};
adcModes = {'float', '5bit'};

for c = 1:2
    for p = 1:2
        for a = 1:2
            for fz = [false, true]
                idx = idx + 1;
                ov = struct();
                ov.channelMode = channels{c};
                if strcmp(channels{c}, 'awgn')
                    ov.pathDelays = 2;
                    ov.pathPowers = 1;
                    ov.maxFingers = 1;
                else
                    ov.pathDelays = [2; 7];
                    ov.pathPowers = [1; 0.36];
                    ov.speedKmh = 30;
                    ov.maxFingers = 2;
                end
                ov.EbNoDb = ebnos(c);
                ov.measureFrames = 3000;
                ov.startupFrames = 5;
                ov.seed = 20265000 + c*100 + p*10;
                ov.agcMinGainDb = -48;
                ov.agcMaxGainDb = 48;
                ov.freezeAgcAfterStartup = fz;
                ov.runGenie = true;
                ov.runFrozenH = false;
                ov.runNormMrc = false;

                jobs(idx) = struct('id', idx, 'channelMode', channels{c}, ...
                    'profile', profiles{p}, 'agcFrozen', fz, 'adcMode', adcModes{a}, ...
                    'EbNoDb', ebnos(c), 'measureFrames', 3000, 'blockSec', 1.0, ...
                    'seed', ov.seed, 'overrides', ov);
            end
        end
    end
end
end
