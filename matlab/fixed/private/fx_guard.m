function fx_guard(x, name)
% Require exact integer headroom, including before cancellation.
assert(all(isfinite(x(:))) && all(abs(x(:)) < 2^53), ...
    'fx:Exactness', 'Node %s: intermediate integer magnitude must be below 2^53.', name);
end
