function out = fx_log(action, name, over)
% Run-local persistent logger; callers explicitly reset at each run boundary.
persistent names counts totals firsts
if isempty(names) || strcmp(action, 'reset')
    names = strings(0,1);
    counts = zeros(0,1);
    totals = zeros(0,1);
    firsts = zeros(0,1);
end
if strcmp(action, 'record') || strcmp(action,'zero')
    name = string(name);
    assert(isscalar(name) && strlength(name) > 0, 'fx:Name', 'Node name must be nonempty scalar text.');
    k = find(names == name, 1);
    if isempty(k)
        k = numel(names) + 1;
        names(k,1) = name;
        counts(k,1) = 0;
        totals(k,1) = 0;
        firsts(k,1) = NaN;
    end
    if strcmp(action,'zero')
        totals(k)=totals(k)+over;
        if nargout>0
            out=table(names,counts,totals,firsts,'VariableNames',{'Node','Count','TotalSamples','FirstOccurrence'});
        end
        return
    end
    at = find(over(:), 1);
    if isnan(firsts(k)) && ~isempty(at)
        firsts(k) = totals(k) + at;
    end
    counts(k) = counts(k) + nnz(over);
    totals(k) = totals(k) + numel(over);
end
if nargout > 0
    out = table(names, counts, totals, firsts, ...
        'VariableNames', {'Node','Count','TotalSamples','FirstOccurrence'});
end
end
