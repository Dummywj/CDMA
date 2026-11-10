function o=fixed_quant_config(stage,f)
% Candidate formats for the step-4 characterization; W includes the sign.
o=struct('fixed',struct(),'fx',struct('nodes',struct(),'exactFIR',true));
if strcmp(stage,'selected')
 if nargin<2,f=[6 2 4 3 4 4 8];end
 names={'tx','adc','mf','search','pilot','rake','soft'};
 for j=1:numel(f)
  part=fixed_quant_config(names{j},f(j));
  keys=fieldnames(part.fixed);for k=1:numel(keys),o.fixed.(keys{k})=part.fixed.(keys{k});end
  keys=fieldnames(part.fx.nodes);
  for k=1:numel(keys)
   key=keys{k};v=part.fx.nodes.(key);
   if isfield(o.fx.nodes,key) && o.fx.nodes.(key).F>v.F,continue;end
   o.fx.nodes.(key)=v;
  end
  if isfield(part,'viterbi'),o.viterbi=part.viterbi;end
 end
 return
end
switch stage
 case 'tx'
  o.fixed=struct('Tx',true,'TxFIR',true);
  put({'tx.syncAmplitude','tx.syncWalsh','tx.pilotWalsh','tx.amplitudes','tx.sum12','tx.sum','tx.input'},3,2);
  put({'tx.pn'},1,10);put({'tx.spread','tx.fir.input'},3,f);put({'tx.fir.out'},2,8);
  put({'tx.fir.coef'},1,10);put({'tx.fir.product'},2,f+10);put({'tx.fir.acc'},4,f+10);
 case 'adc'
  o.fixed.ADC=true;put({'adc.code'},3,f);put({'adc.physical'},8,12);
 case 'mf'
  o.fixed.MF=true;put({'mf.input','mf.out'},8,f);put({'mf.coef'},1,10);
  put({'mf.product'},7,f+10);put({'mf.acc'},10,f+10);
 case 'search'
  o.fixed.Searcher=true;put({'search.input'},8,f);put({'search.pn'},1,f+4);
  put({'search.product'},9,f);put({'search.coherent'},14,f);put({'search.scaled'},3,f+4);
  put({'search.square'},4,2*f+4);put({'search.energy'},7,2*f+4);
  put({'search.floor'},11,2*f+4);put({'search.peakScaled','search.threshold'},12,2*f+4);
 case 'pilot'
  o.fixed.PilotEstimate=true;put({'finger.input'},8,f);put({'finger.pn'},1,f+4);
  put({'pilot.product'},9,f);put({'pilot.acc'},18,f);put({'pilot.scaled'},2,f+8);
  put({'pilot.coef'},2,f+4);put({'pilot.h'},3,f);
 case 'rake'
  o.fixed.RakeTraffic=true;put({'finger.input'},8,f);put({'finger.pn'},1,f+4);
  put({'rake.h'},3,f+2);put({'rake.despread','rake.walsh'},9,f);
  put({'rake.acc'},12,f);put({'rake.average','rake.symbol'},6,f);
  put({'rake.amplitude'},2,0);put({'rake.weighted'},6,f);put({'rake.combine'},7,f);
 case 'soft'
  o.fixed.Soft=true;b=4;if f>=7,b=6;end;if f>=8,b=8;end;put({'soft.out'},6,b);
  o.viterbi=struct('mode','fixed','q',f,'scale',2^(f-3),'metricWidth',f+5, ...
   'branchWidth',f+1,'normalization','minimum','depth',40);
 otherwise,error('Unknown quantization stage: %s',stage);
end
 function put(names,i,b)
  for nodeIndex=1:numel(names)
   o.fx.nodes.(matlab.lang.makeValidName(names{nodeIndex}))=fx_fmt(i+b,b);
  end
 end
end
