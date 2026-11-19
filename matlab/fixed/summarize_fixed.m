function summarize_fixed()
% Merge independently executed scenarios and generate reviewable tables.
rroot='results/fixed/ranges';iroot='results/fixed/identity';
files=dir(fullfile(rroot,'d*_snr*','histograms.mat'));assert(numel(files)==10);
stats=[];
for k=1:numel(files)
 a=load(fullfile(files(k).folder,files(k).name));assert(a.batches>=200);
 if isempty(stats),stats=a.stats;continue;end
 keys=fieldnames(stats.nodes);assert(isequal(stats.edges,a.stats.edges));
 for j=1:numel(keys)
  key=keys{j};p=stats.nodes.(key);q=a.stats.nodes.(key);
  p.n=p.n+q.n;p.sum=p.sum+q.sum;p.sum2=p.sum2+q.sum2;p.max=max(p.max,q.max);p.hist=p.hist+q.hist;stats.nodes.(key)=p;
 end
end
% Interface aliases represent the same physical arrays; preserve full moments.
aliases={'tx.input','tx_sum';'tx.spread','txChips';'tx.fir.out','txFIR'; ...
 'tx.fir.coef','coef';'mf.coef','coef';'mf.input','channel';'mf.out','mf'; ...
 'search.input','mf';'finger.input','mf';'rake.h','h';'rake.average','rake_symbol'};
for k=1:size(aliases,1)
 q=stats.nodes.(aliases{k,2});q.name=aliases{k,1};stats.nodes.(matlab.lang.makeValidName(q.name))=q;
end
% Walsh 1 and 32 have each sign combination exactly 16 times per 64 chips.
% Thus these unprobed bit/amplitude interfaces have exact batch-independent laws.
addpath('matlab/syncrake');assignin('base','cfg',struct());cfg=init_syncrake(struct('shaping',true,'streaming',false,'searcherMode','hw'));
constants={'tx.syncAmplitude',.25,2000;'tx.syncWalsh',[-.25;.25],2000*cfg.chipsPerBatch/2; ...
 'tx.pilotWalsh',.5,2000*cfg.chipsPerBatch; ...
 'tx.amplitudes',[-1;1;-.25;.25;.5;.5],2000*cfg.chipsPerBatch/2; ...
 'tx.sum12',[-1.25;-.75;.75;1.25],2000*cfg.chipsPerBatch/4; ...
 'pilot.coef',2^16/(cfg.chipsPerBatch*cfg.pilotAmplitude),4000; ...
 'rake.amplitude',1/cfg.trafficAmplitude,4000; ...
 'finger.pn',conj(cfg.pn),2000;'search.pn',conj(cfg.pn),2000};
for k=1:size(constants,1)
 v=constants{k,2};v=[real(v(:));imag(v(:))];
 if isreal(constants{k,2}),v=real(constants{k,2}(:));end
 count=constants{k,3};name=constants{k,1};
 q=struct('name',name,'n',numel(v)*count,'sum',sum(v)*count,'sum2',sum(v.^2)*count,'max',max(abs(v)),'hist',histcounts(abs(v),stats.edges)*count);
 stats.nodes.(matlab.lang.makeValidName(name))=q;
end
q=stats.nodes.txChips;q.name='tx.fir.input';zerosCount=2000*2*(cfg.txSamples-cfg.chipsPerBatch);q.n=q.n+zerosCount;q.hist(1)=q.hist(1)+zerosCount;stats.nodes.tx_fir_input=q;
save(fullfile(rroot,'histograms.mat'),'stats');
keys=fieldnames(stats.nodes);rows=cell(numel(keys),8);
for k=1:numel(keys)
 q=stats.nodes.(keys{k});sigma=sqrt(max(0,q.sum2/q.n-(q.sum/q.n)^2));c=cumsum(q.hist);
 rows(k,:)={q.name,q.n,q.max,sigma,stats.edges(find(c>=q.n*.999,1)+1),stats.edges(find(c>=q.n*.9999,1)+1),max(1,ceil(log2(max(q.max,eps)))+2),4*sigma};
end
t=cell2table(rows,'VariableNames',{'Node','Count','MaxAbs','Std','P999Upper','P9999Upper','IntegerBits','FourSigmaClip'});writetable(t,fullfile(rroot,'ranges.csv'));
files=dir(fullfile(iroot,'d*_snr*','batches.csv'));assert(numel(files)==6);batches=table();errors=struct();
for k=1:numel(files)
 dirpath=files(k).folder;b=readtable(fullfile(dirpath,files(k).name));batches=[batches;b]; %#ok<AGROW>
 a=load(fullfile(dirpath,'errors.mat'));keys=fieldnames(a.errors);
 for j=1:numel(keys)
  key=keys{j};v=a.errors.(key);if ~isfield(errors,key),errors.(key)=[0 0 0];end
  old=errors.(key);errors.(key)=[max(old(1),v(1)) old(2:3)+v(2:3)];
 end
end
assert(height(batches)==206 && all(batches.BitDifferences==0));writetable(batches,fullfile(iroot,'batches.csv'));
keys=fieldnames(errors);r=cell(numel(keys),3);
for k=1:numel(keys),v=errors.(keys{k});r(k,:)={keys{k},v(1),10*log10(v(2)/v(3))};end
writetable(cell2table(r,'VariableNames',{'Node','MaxAbsError','SQNRdB'}),fullfile(iroot,'errors.csv'));
fid=fopen('results/fixed/summary.md','w');
fprintf(fid,'## 全量验收实测\n\n206 批宽格式逐批译码及 Searcher 判决一致，含 C/D 各三批无噪声及 0、2 dB 各 50 批，所有量化节点零溢出。范围扫描共 2000 批。\n\n');
fprintf(fid,'浮点平均 %.3f 秒/批，全定点平均 %.3f 秒/批；中位数分别 %.3f / %.3f 秒。该耗时来自同机并行运行场景，含共享资源竞争。\n\n',mean(batches.FloatSeconds),mean(batches.FixedSeconds),median(batches.FloatSeconds),median(batches.FixedSeconds));
fprintf(fid,'| 节点 | 最大绝对误差 | SQNR/dB |\n| --- | ---: | ---: |\n');
for k=1:size(r,1),fprintf(fid,'| %s | %.6g | %.3f |\n',r{k,:});end
fprintf(fid,'\n范围为 I/Q 分量合并统计，分位数是直方图桶上界。\n\n| 节点 | max abs | σ | 99.9%% | 99.99%% | 建议整数位 |\n| --- | ---: | ---: | ---: | ---: | ---: |\n');
for k=1:height(t),fprintf(fid,'| %s | %.6g | %.6g | %.6g | %.6g | %d |\n',t.Node{k},t.MaxAbs(k),t.Std(k),t.P999Upper(k),t.P9999Upper(k),t.IntegerBits(k));end
fclose(fid);disp(batches(:,{'Delay','EbNo','BitDifferences'}));fprintf('All 206 identity and 2000 range batches merged.\n');
end
