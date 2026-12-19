function eight_resid(name,x,y,lo,hi)
global probe_name probe_stats
if ~strcmp(name,probe_name) && ~startsWith(name,[probe_name '.']), return; end
d=y(:)-x(:);
clip=abs(min(max(y(:),lo),hi)-y(:));
probe_stats=probe_stats+[numel(d) sum(d) sum(d.^2) nnz(abs(d)==.5) sum(clip)];
end
