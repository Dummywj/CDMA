function fmt = fx_fmt(W, F, varargin)
%FX_FMT Construct a validated fixed-point format (name/value options).
p = inputParser;
addRequired(p, 'W', @(v) isnumeric(v) && isscalar(v) && isreal(v) && isfinite(v) && v == fix(v) && v >= 1 && v <= 53);
addRequired(p, 'F', @(v) isnumeric(v) && isscalar(v) && isreal(v) && isfinite(v) && v == fix(v) && v >= 0 && v <= 52);
addParameter(p, 'signed', true, @(v) islogical(v) && isscalar(v));
addParameter(p, 'round', 'round', @(v) any(strcmp(v, {'floor','round','convergent'})));
addParameter(p, 'overflow', 'sat', @(v) any(strcmp(v, {'sat','wrap'})));
parse(p, W, F, varargin{:});
fmt = p.Results;
fmt.W = double(fmt.W);
fmt.F = double(fmt.F);
fmt.round = char(fmt.round);
fmt.overflow = char(fmt.overflow);
end
