function y = fx_acc(x, fmt, name, dim, mode)
%FX_ACC Zero-initialized register, quantized after every addition along dim.
% Fast mode falls back unless a conservative no-overflow proof succeeds.
if nargin < 3
    name = 'acc';
end
if nargin < 4 || isempty(dim)
    dim = find(size(x) ~= 1, 1);
    if isempty(dim)
        dim = 1;
    end
end
if nargin < 5
    mode = 'sequential';
end
if isa(x,'fx_value')
 y=fx_integer_acc(x,fmt,name,dim,mode);return
end
fx_validate(fmt);
fx_input(x, name);
validateattributes(dim, {'double'}, {'scalar','integer','positive','finite'});
assert(any(strcmp(mode, {'sequential','fast'})), 'fx:Mode', 'Unknown accumulator mode.');
if ~isreal(x)
    y = complex(fx_acc(real(x), fmt, [char(name) '.re'], dim, mode), ...
        fx_acc(imag(x), fmt, [char(name) '.im'], dim, mode));
    return;
end
order = [dim, 1:dim-1, dim+1:max(ndims(x),dim)];
v = permute(x, order);
shape = size(v);
n = size(v,1);
v = reshape(v, n, prod(shape(2:end)));
s = zeros(1, size(v,2));
q = pow2(v, fmt.F);
lo = -double(fmt.signed) * 2^(fmt.W - double(fmt.signed));
hi = 2^(fmt.W - double(fmt.signed)) - 1;
% Absolute-sum bound also proves all cumsum integer additions are exact.
bound = sum(abs(q),1);
canFast = all(isfinite(q(:))) && all(q(:) == fix(q(:))) && ...
    all(bound < 2^53) && all(sum(max(q,0),1) <= hi) && all(sum(min(q,0),1) >= lo);
if strcmp(mode, 'fast') && canFast
    if n > 0
        prefixes = cumsum(q,1);
        s = pow2(prefixes(end,:), -fmt.F);
        if fx_trace('enabled'),fx_trace('record',name,reshape(prefixes.',[],1)*2^-fmt.F);end
    end
    fx_log('record', name, false(size(v)));
else
    for k = 1:n
        s = fx_add(s, v(k,:), fmt, name);
    end
end
shape(1) = 1;
y = ipermute(reshape(s, shape), order);
end
