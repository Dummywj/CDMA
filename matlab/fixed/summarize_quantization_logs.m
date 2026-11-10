function summarize_quantization_logs(phase)
% Persist aggregate node overflow evidence and the precise selected formats.
base='results/fixed/quantization';files=dir(fullfile(base,phase,'task_*.mat'));
totals=struct();
archives={};
if strcmp(phase,'acceptance')
 archives={load('results/searcher-hw/C-hw/sweep.mat'),load('results/searcher-hw/D-hw/sweep.mat')};
end
for j=1:numel(files)
 a=load(fullfile(files(j).folder,files(j).name),'logs','vitlog','result');reports=a.logs;
 if ~isempty(archives)
  for i=1:height(a.result)
   r=a.result(i,:);old=archives{1+(r.Delay==7.5)};k=find(old.ebnoGrid==r.EbNo);
   assert(r.FloatErrors==old.batchErrors(r.Batch+1,k) && r.FloatLocked==old.locks(r.Batch+1,k),'Float archive mismatch');
  end
 end
 if isfield(a,'vitlog'),reports{end+1}=a.vitlog;end %#ok<AGROW>
 for r=1:numel(reports)
  t=reports{r};
  for k=1:height(t)
   key=matlab.lang.makeValidName(char(t.Node(k)));v=[t.Count(k) t.TotalSamples(k)];
   if ~isfield(totals,key),totals.(key)=v;else,totals.(key)=totals.(key)+v;end
  end
 end
end
names=fieldnames(totals);rows=cell(numel(names),4);
for k=1:numel(names),v=totals.(names{k});rows(k,:)={names{k},v(1),v(2),v(1)/v(2)};end
writetable(cell2table(rows,'VariableNames',{'Node','Overflows','Samples','Rate'}),fullfile(base,[phase '-overflow.csv']));
o=fixed_quant_config('selected');names=fieldnames(o.fx.nodes);rows=cell(numel(names),7);
for k=1:numel(names),f=o.fx.nodes.(names{k});rows(k,:)={names{k},f.W,f.F,f.W-f.F,f.signed,f.round,f.overflow};end
rows=[rows;{'agc_detector',28,12,16,true,'round','sat'; ...
 'agc_square',50,24,26,true,'round','sat';'agc_acc',52,24,28,true,'round','sat'; ...
 'vit_soft',o.viterbi.q,0,o.viterbi.q,false,'round','sat'; ...
 'vit_branch',o.viterbi.branchWidth,0,o.viterbi.branchWidth,false,'round','sat'; ...
 'vit_path',o.viterbi.metricWidth,0,o.viterbi.metricWidth,false,'round','sat'}];
writetable(cell2table(rows,'VariableNames',{'Node','W','F','IntegerBitsIncludingSign','Signed','Round','Overflow'}),fullfile(base,'selected-formats.csv'));
save(fullfile(base,'selected-config.mat'),'o');
if ~isempty(archives),fprintf('Fresh float errors/locks match archived float batches at every acceptance point PASS\n');end
end
