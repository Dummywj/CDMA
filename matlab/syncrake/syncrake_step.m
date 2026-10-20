function y = syncrake_step(stage, u)
% Implement the synchronization and two-path Rake teaching stages.
cfg = evalin('base', 'cfg');
u = u(:);
switch stage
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
        y = cfg.syncAmplitude * kron(repelem(1-2*u,4), cfg.syncWalsh);
    case 'PilotWalsh'
        y = real(u(1))*ones(cfg.chipsPerBatch,1);
    case 'IQSpread'
        y = u .* cfg.pn;
    case 'TwoPathAWGN'
        batch = round(real(u(end))/cfg.batchSeconds);
        x = u(1:end-1);
        assert(numel(x)==cfg.chipsPerBatch);
        y = zeros(cfg.rxChips,1);
        for k = 1:numel(cfg.pathDelays)
            idx = (1:cfg.chipsPerBatch) + cfg.pathDelays(k);
            y(idx) = y(idx) + cfg.pathGains(k)*x;
        end
        if cfg.noiseEnabled
            variance = cfg.trafficAmplitude^2 * cfg.chipRate / ...
                (192/0.02) / 10^(cfg.EbNoDb/10);
            % noiseSeedOffset separates the noise of different Eb/N0 points.
            stream = RandStream('mt19937ar', ...
                'Seed', cfg.seed + 100000 + cfg.noiseSeedOffset + batch);
            y = y + sqrt(variance/2) * complex( ...
                randn(stream,cfg.rxChips,1), randn(stream,cfg.rxChips,1));
        end
    case 'MatchFilter'
        % One sample per chip: the rectangular matched-filter interface is
        % an identity operation, with an explicit zero group delay.
        if cfg.samplesPerChip == 1
            y = u;
        else
            taps = cfg.matchFilterTaps(:);
            filtered = filter(taps, 1, u);
            y = filtered(cfg.matchFilterGroupDelay+1: ...
                cfg.matchFilterGroupDelay+cfg.rxChips);
        end
    case 'SyncSearch'
        rx = u(1:cfg.rxChips);
        ref = sync_waveform(cfg);
        delays = (cfg.searchMinDelay:cfg.searchMaxDelay).';
        metric = zeros(size(delays));
        refEnergy = sum(abs(ref).^2);
        for k = 1:numel(delays)
            tau = delays(k);
            segment = rx(tau+1:tau+cfg.searchLength);
            metric(k) = abs(sum(segment .* conj(ref))) / ...
                sqrt(max(sum(abs(segment).^2)*refEnergy, eps));
        end
        [peak1, i1] = max(metric);
        available = abs(delays-delays(i1)) >= cfg.minPathSeparation;
        candidate = metric;
        candidate(~available) = -inf;
        [peak2, i2] = max(candidate);
        if ~isfinite(peak2)
            i2 = i1;
            peak2 = peak1;
        end
        % Noise floor: mean metric of delays away from both selected peaks.
        floorMask = available & abs(delays-delays(i2)) >= cfg.minPathSeparation;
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
        rx = u(1:cfg.rxChips);
        meta = real(u(cfg.rxChips+1:cfg.rxChips+6));
        tau = round(meta(2:3));
        ref = cfg.pilotAmplitude * cfg.pn;
        h = zeros(2,1);
        denom = sum(abs(ref).^2);
        for k = 1:2
            segment = rx(tau(k)+1:tau(k)+cfg.chipsPerBatch);
            h(k) = sum(segment .* conj(ref)) / denom;
        end
        y = [u; h];
    case 'HEstimate'
        y = u(end-1:end);
    case 'RakeTraffic'
        rx = u(1:cfg.rxChips);
        meta = real(u(cfg.rxChips+1:cfg.rxChips+6));
        tau = round(meta(2:3));
        h = u(end-1:end);
        if meta(1) < 0.5
            % A failed synchronization attempt must not be treated as a
            % valid traffic observation.
            y = zeros(1536,1);
            return
        end
        z = zeros(1536,2,'like',u);
        for k = 1:2
            segment = rx(tau(k)+1:tau(k)+cfg.chipsPerBatch);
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

function y = sync_waveform(cfg)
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
