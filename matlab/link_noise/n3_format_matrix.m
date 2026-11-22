function spec = n3_format_matrix(formats)
% The N3 kernels cover the receiver width table's signed, rounded saturation.
spec = zeros(2, numel(formats));
for k = 1:numel(formats)
    fmt = formats{k};
    assert(fmt.signed && strcmp(fmt.round, 'round') && strcmp(fmt.overflow, 'sat'));
    spec(:, k) = [fmt.W; fmt.F];
end
end
