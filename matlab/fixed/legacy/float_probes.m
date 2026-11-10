function float_probes(n,c)
% Probe the float equivalents of arithmetic registers, including FIR prefixes.
fields=fieldnames(n);for k=1:numel(fields),range_probe(fields{k},n.(fields{k}));end
range_probe('tx.sum',real(n.txChips.*conj(c.pn)));
range_probe('tx.pn',c.pn);
w=n.channel(1:4096);range_probe('agc.detector',w);range_probe('agc.square',abs(w).^2);range_probe('agc.acc',cumsum(abs(w).^2));e=max(-16,min(16,round(-0.5*log2(mean(abs(w).^2)))));
range_probe('adc.code',n.channel*2^e);range_probe('adc.physical',n.channel);
range_probe('coef',c.matchFilterTaps);
s=zeros(c.txSamples,1);s(1:4:c.chipsPerBatch*4)=n.txChips;
firprobe(s,c.matchFilterTaps,'tx.fir');firprobe(n.channel,c.matchFilterTaps,'mf');
for j=1:2
 v=n.(sprintf('finger%d',j));p=v.*conj(c.pn);
 range_probe('pilot.product',p);range_probe('pilot.acc',cumsum(p));
 range_probe('pilot.scaled',sum(p)/2^16);range_probe('pilot.h',n.h(j));
 range_probe('rake.despread',p);w=reshape(p,64,[]).*c.trafficWalsh;
 range_probe('rake.walsh',w);range_probe('rake.acc',cumsum(w,1));
 z=sum(w,1).'/(64*c.trafficAmplitude);range_probe('rake.symbol',z);
 weighted(:,j)=z*conj(n.h(j)); %#ok<AGROW>
end
range_probe('rake.weighted',weighted);range_probe('rake.combine',sum(weighted,2));
range_probe('soft.out',real(sum(weighted,2)));
for delay=c.searchMinDelaySamples:c.searchMaxDelaySamples
 p=n.mf(delay+(1:4:c.chipsPerBatch*4)).*conj(c.pn);
 range_probe('search.product',p);
 a=cumsum(reshape(p,c.searcherNc,c.searcherM),1);
 range_probe('search.coherent',a);z=a(end,:)/2^11;
 range_probe('search.scaled',z);energy=abs(z).^2;
 range_probe('search.square',energy);range_probe('search.energy',cumsum(energy));
end
% Probe the actual off-peak selection and comparison operands.
m=n.metric/2^22;delays=(c.searchMinDelaySamples:c.searchMaxDelaySamples).';
[peak1,i1]=max(m);available=abs(delays-delays(i1))>=c.minPathSeparationSamples;
q=m;q(~available)=-inf;[peak2,i2]=max(q);
idx=find(available & abs(delays-delays(i2))>=c.minPathSeparationSamples);
count=2^floor(log2(numel(idx)));fs=cumsum(m(idx(1:count)));
range_probe('search.floor',fs);range_probe('search.peakScaled',[peak1;peak2]*count);
range_probe('search.threshold',c.searcherThreshold*fs(end));
end
function firprobe(x,h,name)
a=zeros(size(x));
for k=1:numel(h)
 p=x(1:end-k+1)*h(k);range_probe([name '.product'],p);
 a(k:end)=a(k:end)+p;range_probe([name '.acc'],a(k:end));
end
end
