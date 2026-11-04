function fx_validate(fmt)
% Validate manually constructed formats as well as constructor output.
assert(isstruct(fmt) && isscalar(fmt) && all(isfield(fmt, ...
    {'W','F','signed','round','overflow'})), 'fx:Format', 'Invalid format structure.');
fx_fmt(fmt.W, fmt.F, 'signed', fmt.signed, 'round', fmt.round, 'overflow', fmt.overflow);
end
