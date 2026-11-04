function meta = syncrake_hwdecision(metric,cfg)
% Deterministic peak exclusion and power-of-two off-peak floor count.
delays=(cfg.searchMinDelaySamples:cfg.searchMaxDelaySamples).';
[peak1,i1]=max(metric);
available=abs(delays-delays(i1))>=cfg.minPathSeparationSamples;
candidate=metric; candidate(~available)=-inf;
[peak2,i2]=max(candidate);
if ~isfinite(peak2), i2=i1; peak2=peak1; end
idx=find(available & abs(delays-delays(i2))>=cfg.minPathSeparationSamples);
assert(~isempty(idx),'Search window must contain off-peak candidates.');
% Take the first 2^floor(log2(K)) eligible delays in ascending order.
count=1;
while 2*count<=numel(idx), count=2*count; end
floorSum=sum(metric(idx(1:count)));
% Cross multiplication implements the average without a division.
lock=double(peak1>0 && peak1*count>=cfg.searcherThreshold*floorSum);
second=peak2>0 && peak2*count>=cfg.searcherThreshold*floorSum;
if ~second, i2=i1; end
selected=sort([delays(i1);delays(i2)]);
% Ratios are diagnostics only and never feed the decision path.
ratios=[peak1;peak2]*count/max(floorSum,eps);
meta=[lock;selected;ratios;delays(i1)];
end
