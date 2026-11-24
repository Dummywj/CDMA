function summarize_heuristic(mode, variants, suffix)
% Paired bootstrap for BER crossings, or low-rate and AGC sanity outputs.
if nargin < 1, mode = "ber"; end
outDir = fullfile(pwd, 'results', 'link-search', 'heuristic');
if nargin < 2, variants = ["wide_f1", "heuristic_nosat", "heuristic_best"]; end
if nargin < 3, suffix = ""; end
if mode == "ber" || mode == "pilot"
    scenarios = ["awgn", "qs_integer", "qs_half"];
    rng(20291118, 'twister');
    summary = {};
    curves = {};
    for scenario = scenarios
        [errors, bits, snrs, strata, weights] = load_paired(outDir, mode, scenario, variants);
        if isempty(errors), continue; end
        rates = errors ./ bits;
        estimates = weighted_average(rates, strata, weights);
        if mode == "pilot"
            for v = 1:numel(variants)
                fprintf('%s %s %d blocks/calls: BER %.5g\n', scenario, variants(v), size(rates,1), estimates(1,1,v));
            end
            continue
        end
        points = reshape(estimates, [numel(snrs), numel(variants)]);
        crossings = crossing(snrs, points);
        draws = zeros(5000, numel(variants));
        for b = 1:size(draws, 1)
            resampled = [];
            for stratum = 1:numel(weights)
                i = find(strata == stratum);
                resampled = [resampled; i(randi(numel(i), numel(i), 1))]; %#ok<AGROW>
            end
            probs = weighted_average(rates(resampled,:,:), strata(resampled), weights);
            draws(b,:) = crossing(snrs, reshape(probs, [numel(snrs), numel(variants)]));
        end
        for v = 1:numel(variants)
            losses = draws(:,v) - draws(:,1);
            ci = prctile(losses(isfinite(losses)), [2.5 97.5]);
            bracketed = sum(all(draws(:,[1 v]) >= snrs(1) & draws(:,[1 v]) <= snrs(end), 2));
            summary(end+1,:) = {scenario, variants(v), size(rates,1), crossings(v), ...
                crossings(v) - crossings(1), ci(1), ci(2), bracketed / size(draws,1)}; %#ok<AGROW>
            for j = 1:numel(snrs)
                curves(end+1,:) = {scenario, variants(v), snrs(j), points(j,v), sum(bits(:,j,v))}; %#ok<AGROW>
            end
            fprintf('%s %s %d blocks/calls: crossing %.4f, loss %+.4f [%+.4f,%+.4f]\n', ...
                scenario, variants(v), size(rates,1), crossings(v), crossings(v)-crossings(1), ci);
        end
    end
    if ~isempty(summary)
        write_table(summary, {'Scenario','Variant','Units','CrossingDb','LossDb','LowDb','HighDb','BootstrapBracketShare'}, ...
            fullfile(outDir, 'ber_summary' + suffix + '.csv'));
        write_table(curves, {'Scenario','Variant','EbNoDb','BER','Bits'}, fullfile(outDir, 'ber_curves' + suffix + '.csv'));
    end
elseif mode == "ratecheck"
    [errors, bits] = load_paired(outDir, mode, "awgn_4800", variants);
    assert(~isempty(errors), 'No paired 4800 shards.');
    rng(20291119, 'twister');
    cubes = reshape(errors, size(errors, 1), []);
    rates = sum(cubes, 1) ./ reshape(sum(bits, 1), 1, []);
    denom = bits(1);
    index = randi(size(cubes, 1), size(cubes, 1), 5000);
    rows = {};
    for v = 1:numel(variants)
        delta = cubes(:,v) - cubes(:,1);
        ci = prctile(mean(delta(index), 1) / denom, [2.5, 97.5]);
        rows(end+1,:) = {variants(v), size(cubes,1)*15, rates(v), rates(v)-rates(1), ci(1), ci(2)}; %#ok<AGROW>
        fprintf('%s: BER %.5g, paired difference %+.5g [%+.5g,%+.5g]\n', ...
            variants(v), rates(v), rates(v)-rates(1), ci);
    end
    write_table(rows, {'Variant','Frames','BER','Difference','Low','High'}, fullfile(outDir, 'ratecheck' + suffix + '.csv'));
else
    sanity(outDir, variants, suffix);
end
end

function [errors, bits, snrs, strata, weights] = load_paired(outDir, mode, scenario, variants)
listing = dir(fullfile(outDir, sprintf('%s_%s_%s_*.mat', mode, scenario, variants(1))));
errors = [];
bits = [];
strata = [];
weights = [];
snrs = [];
for k = 1:numel(listing)
    basename = listing(k).name;
    paths = strings(size(variants));
    for v = 1:numel(variants)
        paths(v) = fullfile(outDir, replace(basename, variants(1), variants(v)));
    end
    if ~all(isfile(paths)), continue; end
    payload = cellfun(@load, cellstr(paths), 'UniformOutput', false);
    snrs = payload{1}.snrs;
    weights = payload{1}.weights;
    if startsWith(scenario, "awgn")
        % Preserve clusters of consecutive frames across all paired SNR points.
        frameCount = numel(payload{1}.data{1}.frameErrors);
        block = 15;
        assert(mod(frameCount, block) == 0);
        units = frameCount / block;
        shards = ones(units, 1);
    else
        units = size(payload{1}.data, 1);
        shards = payload{1}.strata;
    end
    e = zeros(units, numel(snrs), numel(variants));
    n = zeros(size(e));
    for v = 1:numel(variants)
        data = payload{v}.data;
        assert(isequal(payload{v}.indices, payload{1}.indices) && ...
            isequal(payload{v}.snrs, snrs) && isequal(payload{v}.weights, weights));
        for j = 1:numel(snrs)
            if startsWith(scenario, "awgn")
                frames = reshape(data{1,j}.frameErrors, block, []);
                e(:,j,v) = sum(frames, 1).';
                n(:,j,v) = data{1,j}.bits / units;
            else
                e(:,j,v) = cellfun(@(x) sum(x.frameErrors), data(:,j));
                n(:,j,v) = cellfun(@(x) x.bits, data(:,j));
            end
        end
    end
    errors = [errors; e]; %#ok<AGROW>
    bits = [bits; n]; %#ok<AGROW>
    strata = [strata; shards]; %#ok<AGROW>
end
if numel(unique(strata)) ~= numel(weights), errors = []; end
end

function probs = weighted_average(rates, strata, weights)
probs = zeros(1, size(rates, 2), size(rates, 3));
for s = 1:numel(weights)
    probs = probs + weights(s) * mean(rates(strata == s,:,:), 1);
end
end

function x = crossing(snrs, ber)
logBer = log10(ber);
x = snrs(1) + (-3 - logBer(1,:)) .* diff(snrs) ./ (logBer(2,:) - logBer(1,:));
end

function sanity(outDir, variants, suffix)
scenarios = ["awgn_4800", "awgn_2400", "qs_integer_4800", "qs_integer_2400", "step_awgn", "step_qs"];
summary = {};
saturations = {};
stepEvents = {};
for i = 1:numel(scenarios)
    for variant = variants
        scenario = scenarios(i);
        files = dir(fullfile(outDir, sprintf('%s_%s_%s_*.mat', "sanity", scenario, variant)));
        if isempty(files), continue; end
        rate = [];
        strata = [];
        lock = [];
        within1 = [];
        changes = 0;
        sampleBits = 0;
        sat = table();
        for file = files.'
            x = load(fullfile(file.folder, file.name));
            rate = [rate; cellfun(@(r) sum(r.frameErrors) / r.bits, x.data)]; %#ok<AGROW>
            strata = [strata; x.strata]; %#ok<AGROW>
            lock = [lock; cellfun(@(r) r.active, x.data)]; %#ok<AGROW>
            within1 = [within1; cellfun(@(r) r.within1, x.data)]; %#ok<AGROW>
            changes = changes + sum(cellfun(@(r) r.reassignments, x.data));
            sampleBits = sampleBits + sum(cellfun(@(r) r.bits, x.data));
            for k = 1:numel(x.data)
                sat = [sat; x.data{k}.saturation(:,1:3)]; %#ok<AGROW>
            end
            if startsWith(scenario, "step")
                stepData = step_stats(x.data{1});
                for j = 1:size(stepData,1)
                    stepEvents(end+1,:) = [{scenario, variant}, num2cell(stepData(j,:))]; %#ok<AGROW>
                end
            end
        end
        if numel(unique(strata)) ~= numel(x.weights), continue; end
        ber = weighted_average(rate, strata, x.weights);
        summary(end+1,:) = {scenario, variant, ber, mean(lock), mean(within1), changes, numel(rate), sampleBits}; %#ok<AGROW>
        names = unique(sat.Node(sat.Count>0));
        for name = names.'
            matches = sat.Node == name;
            saturations(end+1,:) = {scenario, variant, name, sum(sat.Count(matches)), sum(sat.TotalSamples(matches))}; %#ok<AGROW>
        end
        fprintf('%s %s BER %.5g, mean active %.3f, within1 %.3f\n', ...
            scenario, variant, ber, mean(lock), mean(within1));
    end
end
if ~isempty(summary)
    write_table(summary, {'Scenario','Variant','BER','Active','Within1','Reassignments','Calls','Bits'}, ...
        fullfile(outDir, 'sanity_summary' + suffix + '.csv'));
end
if ~isempty(saturations)
    write_table(saturations, {'Scenario','Variant','Node','Count','Total'}, fullfile(outDir, 'sanity_saturation' + suffix + '.csv'));
end
if ~isempty(stepEvents)
    write_table(stepEvents, {'Scenario','Variant','TimeSec','PowerBeforeDb','PowerAfterDb','GainBeforeDb', ...
        'GainAfterDb','SettlingBlocks','SettlingMs','AllFramesActive'}, fullfile(outDir, 'step_summary' + suffix + '.csv'));
end
end

function rows = step_stats(record)
blockSec = 1024 / 4915200;
edges = find(diff(record.power) ~= 0) + 1;
rows = zeros(numel(edges), 8);
for j = 1:numel(edges)
    edge = edges(j);
    before = median(record.gain(edge-100 : edge-1));
    after = median(record.gain(edge+700 : edge+900));
    % First 32 consecutive blocks in the steady +/-0.5 dB band.
    inBand = abs(record.gain(edge:edge+700) - after) <= 0.5;
    settled = find(conv(double(inBand), ones(32, 1), 'valid') == 32, 1) - 1;
    if isempty(settled), settled = NaN; end
    rows(j,:) = [(edge-1)*blockSec, record.power(edge-1), record.power(edge), before, after, ...
        settled, settled*blockSec*1000, all(any(record.lock(6:end,:), 2))];
end
end

function write_table(rows, names, path)
writetable(cell2table(rows, 'VariableNames', names), path);
end
