function extreme_sanity(variant, output)
% Summarize the Round 2 low-rate and power step harness for both width tables.
outDir = fullfile(pwd, 'results', 'link-search', 'heuristic');
scenarios = ["awgn_4800", "awgn_2400", "qs_integer_4800", "qs_integer_2400", ...
             "qs_half_4800", "qs_half_2400", "step_awgn", "step_qs"];
summary = struct();
for scenario = scenarios
    comparison = struct();
    for name = ["wide_f1" variant]
        suffix = "extreme";
        if name == "wide_f1", suffix = "wide"; end
        ending = 1 + 3 * startsWith(scenario, "qs_");
        s = [];
        rates = [];
        active = [];
        within1 = [];
        bits = 0;
        reassignments = 0;
        for i = 1:ending
            filename = sprintf('sanity_%s_%s_%03d.mat', scenario, name, i);
            data = load(fullfile(outDir, filename));
            s = [s; data.strata]; %#ok<AGROW>
            rates = [rates; cellfun(@(r) sum(r.frameErrors) / r.bits, data.data)]; %#ok<AGROW>
            active = [active; cellfun(@(r) r.active, data.data)]; %#ok<AGROW>
            within1 = [within1; cellfun(@(r) r.within1, data.data)]; %#ok<AGROW>
            bits = bits + sum(cellfun(@(r) r.bits, data.data));
            reassignments = reassignments + sum(cellfun(@(r) r.reassignments, data.data));
        end
        weights = data.weights(:);
        ber = sum(weights .* accumarray(s, rates, [], @mean));
        record = struct('ber', ber, 'active', mean(active), 'within1', mean(within1), ...
            'reassignments', reassignments, 'bits', bits, 'units', numel(s));
        if startsWith(scenario, "step")
            record.steps = step_details(data.data{1});
            expected = 1 + (scenario == "step_qs");
            count = sum(data.data{1}.lock(6:end,:), 2);
            record.all_frames_fully_locked = all(count == expected);
            record.min_active = min(count);
        end
        comparison.(suffix) = record;
    end
    summary.(scenario) = comparison;
end
tmp = output + ".tmp";
fid = fopen(tmp, 'w');
assert(fid >= 0, 'Could not write %s.', tmp);
fprintf(fid, '%s\n', jsonencode(summary, 'PrettyPrint', true));
fclose(fid);
movefile(tmp, output, 'f');
end

function edges = step_details(record)
blockSec = 1024 / 4915200;
indices = find(diff(record.power) ~= 0) + 1;
edges = repmat(struct(), numel(indices), 1);
for i = 1:numel(indices)
    ix = indices(i);
    before = median(record.gain(ix-100:ix-1));
    after = median(record.gain(ix+700:ix+900));
    inBand = abs(record.gain(ix:ix+700) - after) <= 0.5;
    settled = find(conv(double(inBand), ones(32,1), 'valid') == 32, 1) - 1;
    if isempty(settled), settled = NaN; end
    edges(i).time_s = (ix-1) * blockSec;
    edges(i).power_before_db = record.power(ix-1);
    edges(i).power_after_db = record.power(ix);
    edges(i).gain_before_db = before;
    edges(i).gain_after_db = after;
    edges(i).settling_ms = settled * blockSec * 1000;
end
end
