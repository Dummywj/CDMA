function out=range_probe(name,x)
% Streaming component moments and logarithmic absolute-value histograms.
persistent data edges
if strcmp(name,'reset')
 data=struct(); edges=[0 2.^(-30:1/128:40) Inf];out=[];return
end
if strcmp(name,'report')
 out=struct('nodes',data,'edges',edges);return
end
key=matlab.lang.makeValidName(name);
v=real(x(:));if ~isreal(x),v=[v;imag(x(:))];end
if isempty(v),out=[];return;end
h=histcounts(abs(v),edges);
if ~isfield(data,key),data.(key)=struct('name',name,'n',0,'sum',0,'sum2',0,'max',0,'hist',zeros(size(h)));end
q=data.(key);q.n=q.n+numel(v);q.sum=q.sum+sum(v);q.sum2=q.sum2+sum(v.^2);q.max=max(q.max,max(abs(v)));q.hist=q.hist+h;data.(key)=q;out=[];
end
