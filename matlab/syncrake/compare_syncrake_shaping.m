function summary = compare_syncrake_shaping()
% Compare archived A/B curves with shaped C/D/D-int measurements.
root=fileparts(mfilename('fullpath')); repo=fileparts(fileparts(root));
resultRoot=fullfile(repo,'results'); dest=fullfile(resultRoot,'syncrake-shaping');
names={'A','B','C','D','D-int'};
labels={'A：单径基线，理想同步','B：原矩形两径 Rake', ...
    'C：成形，整 chip 两径','D：成形，第二径 +0.5 chip', ...
    'D-int：同 D，Finger 只用整 chip 相位'};
data=cell(1,5); states=cell(1,3);
data{1}=readtable(fullfile(resultRoot,'baseline','ber.csv'));
data{2}=readtable(fullfile(resultRoot,'syncrake','ber.csv'));
for k=3:5
    data{k}=readtable(fullfile(dest,names{k},'ber.csv'));
    states{k-2}=load(fullfile(dest,names{k},'sweep.mat'));
    assert(isequal(sum(states{k-2}.batchErrors,1).',data{k}.BitErrors));
    assert(isequal(sum(states{k-2}.locks,1).',data{k}.SyncLocks));
    smokeFile=fullfile(dest,'smoke',names{k},'sweep.mat');
    if isfile(smokeFile)
        smoke=load(smokeFile,'numBatches','seedIndices','batchErrors','searcherDelays');
        full=states{k-2}; indices=smoke.seedIndices;
        assert(isequal(full.batchErrors(1:smoke.numBatches,indices),smoke.batchErrors));
        assert(isequal(full.searcherDelays(:,1:smoke.numBatches,indices),smoke.searcherDelays));
        fprintf('%s smoke/full-grid seed consistency passed.\n',names{k});
    end
end
for k=1:5
    assert(isequal(data{k}.EbNo_dB,(-4:0.25:6).'));
    assert(all(data{k}.Bits==768000),'Expected the complete 1000-batch sweep.');
    assert(all(abs(data{k}.BER-data{k}.BitErrors./data{k}.Bits)<1e-14));
end
assert(isequal(states{2}.searcherDelays,states{3}.searcherDelays));
assert(isequal(states{2}.locks,states{3}.locks));
fprintf('D/D-int Searcher delays and locks match for all 41000 paired batches.\n');
required=zeros(5,1); fixed=zeros(5,5);
fixedGrid=[0 1 2 4 6];
for k=1:5
    required(k)=required_ebno(data{k}.EbNo_dB,data{k}.BER,1e-3);
    for j=1:numel(fixedGrid)
        fixed(k,j)=data{k}.BER(data{k}.EbNo_dB==fixedGrid(j));
    end
end
summary=table(names.',required,fixed(:,1),fixed(:,2),fixed(:,3),fixed(:,4),fixed(:,5), ...
    'VariableNames',{'Case','EbNoAtBER1eMinus3_dB','BER_at_0dB','BER_at_1dB','BER_at_2dB','BER_at_4dB','BER_at_6dB'});
writetable(summary,fullfile(dest,'comparison.csv')); disp(summary);
% D and D-int share channel samples and Searcher output, so use paired batches.
delta=(states{3}.batchErrors-states{2}.batchErrors)/768;
deltaMean=mean(delta,1).'; deltaSE=std(delta,0,1).'/sqrt(size(delta,1));
paired=table(data{4}.EbNo_dB,deltaMean,deltaSE,deltaMean-1.96*deltaSE,deltaMean+1.96*deltaSE, ...
    'VariableNames',{'EbNo_dB','DintMinusD_BER','PairedBatchSE','CI95_Lower','CI95_Upper'});
writetable(paired,fullfile(dest,'paired-timing-penalty.csv'));
theory=readtable(fullfile(resultRoot,'syncrake','theory.csv'));
fig=figure('Visible','off','Color','white','Position',[100 100 1320 850]);
styles={'s-','o-','^-','d-','x-'};
colors=[0.5 0.2 0.6;0 0.45 0.74;0.25 0.65 0.35;0.9 0.5 0.1;0.8 0.15 0.2];
for k=1:5
    p=data{k}.BER; p(p<=0)=NaN;
    semilogy(data{k}.EbNo_dB,p,styles{k},'Color',colors(k,:), ...
        'LineWidth',1.5,'MarkerSize',4,'DisplayName',labels{k}); hold on;
end
semilogy(theory.EbNo_dB,theory.ConvSoftBound,'--','Color',[0.4 0.4 0.4], ...
    'LineWidth',1.3,'DisplayName','卷积码软判决并联上界（单径理想参照）');
semilogy(theory.EbNo_dB,theory.TwoPathMRCBound,':','Color',[0.2 0.2 0.2], ...
    'LineWidth',1.7,'DisplayName','理想两径 MRC 并联上界（+1.34 dB 能量增益）');
yline(1e-3,'k:','HandleVisibility','off');
grid on; grid minor; xlim([-4 6]); ylim([1e-6 1]);
xlabel('业务信息位 E_b/N_0 (dB, 首径参考)'); ylabel('误码率 BER');
title({'成形与分数 chip 定时：A / B / C / D / D-int', ...
    '每点 1000 批 / 768000 位；零错误点留空；虚线为理想参照'});
set(gca,'FontName','Microsoft YaHei','FontSize',12);
legend('Location','southwest','FontSize',10,'Box','off'); hold off;
exportgraphics(fig,fullfile(dest,'comparison.png'),'Resolution',160);
% MATLAB SVG export garbles mixed CJK/TeX text, so publish the PNG instead.
copyfile(fullfile(dest,'comparison.png'),fullfile(repo,'docs','pic','syncrake-shaping-ber.png'));
close(fig);
fprintf('Comparison and paired timing penalty saved to %s\n',dest);
end

function x=required_ebno(ebno,ber,target)
idx=find(ber(1:end-1)>=target & ber(2:end)<target & ber(2:end)>0,1);
x=NaN;
if ~isempty(idx)
    x=ebno(idx)+(log10(target)-log10(ber(idx)))/ ...
        (log10(ber(idx+1))-log10(ber(idx)))*(ebno(idx+1)-ebno(idx));
end
end
