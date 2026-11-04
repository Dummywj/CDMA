function fx_input(x, name)
% Only doubles carry physical fixed-point values in this API.
assert(isa(x, 'double') && all(isfinite(x(:))), ...
    'fx:Input', 'Node %s: input must be finite double.', name);
end
