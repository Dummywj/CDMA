function y = syncrake_step(stage, u)
% Implement the synchronization and two-path Rake teaching stages.
cfg = evalin('base', 'cfg');
u = u(:);
if ~isfield(cfg,'fixed'), cfg=fixed_config(cfg); end
if fixed_dispatch(stage,cfg)
    y=fixed_stage(stage,u,cfg); return
end
switch stage
    case 'ChannelSum'
        v=reshape(u,[],3); y=(v(:,1)+v(:,2))+v(:,3);
    case 'TrafficSource'
        batch = round(real(u(1))/cfg.batchSeconds);
        stream = RandStream('mt19937ar', 'Seed', cfg.seed + batch);
        y = double(rand(stream, 768, 1) >= 0.5);
    case 'FramePack'
        y = u;
    case 'ConvEncode'
        data = reshape(u, 192, 4);
        encoded = zeros(384,4);
        for k = 1:4
            encoded(:,k) = convenc(data(:,k), cfg.trellis);
        end
        y = encoded(:);
    case 'Interleave'
        data = reshape(u,384,4);
        y = data(cfg.trafficPermutation,:);
        y = y(:);
    case 'TrafficWalsh'
        y = kron(1-2*u, cfg.trafficWalsh);
    case 'SyncSource'
        y = double(mod((0:95)' + floor((0:95)'/7), 2));
    case 'SyncEncode'
        [~, state] = convenc(u, cfg.trellis);
        y = convenc(u, cfg.trellis, state);
    case 'SyncRepeatInterleave'
        data = reshape(repelem(u,2),128,3);
        data = data(cfg.syncPermutation,:);
        y = data(:);
    case 'SyncWalsh'
        if cfg.fixed.Tx
            y=fx_mul(kron(repelem(1-2*u,4),cfg.syncWalsh), ...
                fx_quant(cfg.syncAmplitude,fixed_fmt(cfg,'tx.syncAmplitude',cfg.fx.signal),'tx.syncAmplitude'), ...
                fixed_fmt(cfg,'tx.syncWalsh',cfg.fx.signal),'tx.syncWalsh');
        else
            y = cfg.syncAmplitude * kron(repelem(1-2*u,4), cfg.syncWalsh);
        end
    case 'PilotWalsh'
        y = real(u(1))*ones(cfg.chipsPerBatch,1);
        if cfg.fixed.Tx, y=fx_quant(y,fixed_fmt(cfg,'tx.pilotWalsh',cfg.fx.signal),'tx.pilotWalsh'); end
    case 'IQSpread'
        chips = u .* cfg.pn;
        if cfg.fixed.Tx
            chips=double(fx_cmul(fx_node(u,fixed_fmt(cfg,'tx.input',cfg.fx.signal),'tx.input'),fx_node(cfg.pn,fixed_fmt(cfg,'tx.pn',cfg.fx.coef),'tx.pn'),fixed_fmt(cfg,'tx.spread',cfg.fx.signal),'tx.spread'));
        end
        if cfg.samplesPerChip == 1
            y = chips;
        else
            stuffed = zeros(cfg.txSamples,1);
            stuffed(1:cfg.samplesPerChip:cfg.chipsPerBatch*cfg.samplesPerChip) = chips;
            % Real symmetric taps filter I and Q independently; keep the tail.
            if cfg.fixed.TxFIR
                y=fixed_fir(stuffed,cfg,'tx.fir');
            else
                y = filter(cfg.matchFilterTaps(:),1,stuffed);
            end
        end
    case 'TwoPathAWGN'
        batch = round(real(u(end))/cfg.batchSeconds);
        x = u(1:end-1);
        assert(numel(x)==cfg.txSamples);
        % Streaming reference applies the composite-energy normalization at
        % the analog transmit boundary. Legacy mode keeps unit scale.
        if isfield(cfg,'streaming') && cfg.streaming
            x = cfg.txScale*x;
        end
        y = zeros(cfg.channelSamples,1);
        for k = 1:numel(cfg.pathDelaySamples)
            idx = (1:numel(x)) + cfg.pathDelaySamples(k);
            y(idx) = y(idx) + cfg.pathGains(k)*x;
        end
        if cfg.noiseEnabled
            variance = (cfg.trafficAmplitude*cfg.txScale)^2 * cfg.chipRate / ...
                (192/0.02) / 10^(cfg.EbNoDb/10);
            % Unit-energy taps preserve this complex noise variance after MF
            % and each Finger's decimation. Do not multiply it by the OSR.
            % noiseSeedOffset separates the noise of different Eb/N0 points.
            stream = RandStream('mt19937ar', ...
                'Seed', cfg.seed + 100000 + cfg.noiseSeedOffset + batch);
            y = y + sqrt(variance/2) * complex( ...
                randn(stream,cfg.channelSamples,1), randn(stream,cfg.channelSamples,1));
        end
    case 'MatchFilter'
        if cfg.fixed.ADC, u=fixed_adc(u,cfg); end
        % One sample per chip: the rectangular matched-filter interface is
        % an identity operation, with an explicit zero group delay.
        if cfg.samplesPerChip == 1
            y = u;
        else
            taps = cfg.matchFilterTaps(:);
            if cfg.fixed.MF
                filtered=fixed_fir(u,cfg,'mf');
            else
                filtered = filter(taps, 1, u);
            end
            % Remove the combined Tx/Rx delay without globally decimating.
            y = filtered(cfg.matchFilterGroupDelay+(1:cfg.rxSamples));
        end
    case 'SyncSearch'
        rx = u(1:cfg.rxSamples);
        if isfield(cfg,'searcherMode') && strcmp(cfg.searcherMode,'hw')
            meta = syncrake_hwsearch(rx,cfg);
            y = [rx; complex(meta,0)];
            return
        end
        ref = sync_waveform(cfg);
        delays = (cfg.searchMinDelaySamples:cfg.searchMaxDelaySamples).';
        metric = zeros(size(delays));
        refEnergy = sum(abs(ref).^2);
        if cfg.shaping
            % The non-Nyquist pulse has phase-dependent signal power. A
            % separate denominator per phase can move a peak by one sample;
            % use the same four-phase energy for every delay hypothesis.
            searchEnergy = sum(abs(rx(1:cfg.searchLength*cfg.samplesPerChip)).^2) / ...
                cfg.samplesPerChip;
        end
        for k = 1:numel(delays)
            tau = delays(k);
            segment = rx(tau+1:cfg.samplesPerChip: ...
                tau+cfg.searchLength*cfg.samplesPerChip);
            if cfg.shaping
                energy = searchEnergy;
            else
                energy = sum(abs(segment).^2);
            end
            metric(k) = abs(sum(segment .* conj(ref))) / ...
                sqrt(max(energy*refEnergy, eps));
        end
        [peak1, i1] = max(metric);
        available = abs(delays-delays(i1)) >= cfg.minPathSeparationSamples;
        candidate = metric;
        candidate(~available) = -inf;
        [peak2, i2] = max(candidate);
        if ~isfinite(peak2)
            i2 = i1;
            peak2 = peak1;
        end
        % Noise floor: mean metric of delays away from both selected peaks.
        floorMask = available & abs(delays-delays(i2)) >= cfg.minPathSeparationSamples;
        if any(floorMask)
            noiseFloor = max(mean(metric(floorMask)), eps);
        else
            noiseFloor = eps;
        end
        ratio1 = peak1/noiseFloor;
        ratio2 = peak2/noiseFloor;
        lock = double(ratio1 >= cfg.peakToFloorThreshold);
        if ratio2 < cfg.peakToFloorThreshold
            % Second peak is indistinguishable from noise: fall back to a
            % single Finger by duplicating the first path.
            i2 = i1;
        end
        selectedDelays = sort([delays(i1); delays(i2)]);
        meta = [lock; selectedDelays(1); selectedDelays(2); ...
            ratio1; ratio2; delays(i1)];
        y = [rx; complex(meta,0)];
    case 'SyncMetadata'
        y = real(u(end-5:end));
    case 'PilotEstimate'
        rx = u(1:cfg.rxSamples);
        meta = real(u(cfg.rxSamples+1:cfg.rxSamples+6));
        tau = finger_delays(meta(2:3),cfg);
        ref = cfg.pilotAmplitude * cfg.pn;
        h = zeros(2,1);
        denom = sum(abs(ref).^2);
        for k = 1:2
            % Each Finger chooses its own quarter-chip phase before despreading.
            segment = rx(tau(k)+1:cfg.samplesPerChip: ...
                tau(k)+cfg.chipsPerBatch*cfg.samplesPerChip);
            h(k) = sum(segment .* conj(ref)) / denom;
        end
        y = [u; h];
    case 'HEstimate'
        y = u(end-1:end);
    case 'RakeTraffic'
        rx = u(1:cfg.rxSamples);
        meta = real(u(cfg.rxSamples+1:cfg.rxSamples+6));
        tau = finger_delays(meta(2:3),cfg);
        h = u(end-1:end);
        if meta(1) < 0.5
            % A failed synchronization attempt must not be treated as a
            % valid traffic observation.
            y = zeros(1536,1);
            return
        end
        z = zeros(1536,2,'like',u);
        for k = 1:2
            % Each Finger chooses its own quarter-chip phase before despreading.
            segment = rx(tau(k)+1:cfg.samplesPerChip: ...
                tau(k)+cfg.chipsPerBatch*cfg.samplesPerChip);
            despread = segment .* conj(cfg.pn);
            z(:,k) = (cfg.trafficWalsh.' * reshape(despread,64,[])).' / ...
                (64*cfg.trafficAmplitude);
        end
        weights = conj(h(:));
        denom = sum(abs(h).^2);
        if denom < eps
            y = zeros(1536,1);
        else
            y = real((z * weights) / denom);
        end
    case 'Deinterleave'
        data = reshape(u,384,4);
        restored = zeros(size(data));
        restored(cfg.trafficPermutation,:) = data;
        y = restored(:);
    case 'Viterbi'
        data = reshape(u,384,4);
        if isfield(cfg,'viterbi') && strcmp(cfg.viterbi.mode,'fixed')
            decoded = vit_decode(data,cfg.viterbi);
            y = decoded(:);
            return
        end
        decoded = zeros(192,4);
        for k = 1:4
            decoded(:,k) = vitdec(data(:,k), cfg.trellis, 40, 'trunc', 'unquant');
        end
        y = decoded(:);
    case 'PayloadExtract'
        y = u;
    case 'BatchErrors'
        n = numel(u)/2;
        y = nnz(u(1:n) ~= u(n+1:end))/n;
    otherwise
        error('Unknown syncrake stage: %s', stage);
end
y = double(y(:));
end

function tau = finger_delays(delays,cfg)
% Keep Searcher metadata intact; apply the ablation to both Finger stages.
tau = round(delays);
if cfg.forceIntegerChipTiming
    tau = round(tau/cfg.samplesPerChip)*cfg.samplesPerChip;
    % A fractional upper search bound may round beyond the allocated tail.
    tau = min(tau,floor(cfg.searchMaxDelaySamples/cfg.samplesPerChip)*cfg.samplesPerChip);
end
end

function y = sync_waveform(cfg)
assert(~isfield(cfg,'searcherMode') || ~strcmp(cfg.searcherMode,'hw'), ...
    'Hardware Searcher must never construct a sync-data reference.');
u = double(mod((0:95)' + floor((0:95)'/7), 2));
[~, state] = convenc(u, cfg.trellis);
encoded = convenc(u, cfg.trellis, state);
data = reshape(repelem(encoded,2),128,3);
data = data(cfg.syncPermutation,:);
data = data(:);
y = cfg.syncAmplitude * kron(repelem(1-2*data,4), cfg.syncWalsh);
y = y .* cfg.pn;
y = y(1:cfg.searchLength);
end
