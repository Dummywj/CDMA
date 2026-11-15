function plot_quantization_overview()
% Overlay the paired fixed-point acceptance points on the full-range float
% reference curves (stage 4, C-hw / D-hw, 41 points x 1000 batches).
q='results/fixed/quantization';acc=readtable(fullfile(q,'acceptance-ber.csv'));
ref={'results/searcher-hw/C-hw/ber.csv','results/searcher-hw/D-hw/ber.csv'};
names={'C: [2, 7] chip','D: [2, 7.5] chip'};
fn='Noto Sans CJK SC';
f=figure('Visible','off','Position',[100 100 1000 430]);
for k=1:2
 subplot(1,2,k);fl=readtable(ref{k});a=acc(acc.Delay==7+.5*(k-1),:);
 semilogy(fl.EbNo_dB,fl.BER,'-','LineWidth',1.5,'Color',[0 .447 .741]);hold on;
 semilogy(a.EbNo,a.FixedBER,'s','MarkerSize',7,'LineWidth',1.5,'Color',[.85 .325 .098]);
 yline(1e-3,'k:');grid on;xlim([-4 6]);ylim([1e-6 1]);yticks(10.^(-6:0));
 xlabel('E_b/N_0 (dB)');ylabel('BER');title(names{k});
 legend({'浮点（41 点 × 1000 批）','定点选定方案（5 点 × 1000 批）','BER=10^{-3}'}, ...
   'Location','southwest','FontName',fn);
end
exportgraphics(f,fullfile(q,'selected-ber-overview.png'),'Resolution',160);close(f);
end
