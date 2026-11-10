function plot_quantization(phase)
% Plot paired BER results; MATLAB-generated figures are kept as PNG artifacts.
if nargin<1,phase='acceptance';end
base='results/fixed/quantization';t=readtable(fullfile(base,[phase '-ber.csv']));
f=figure('Visible','off','Position',[100 100 1000 430]);
for k=1:2
 subplot(1,2,k);delay=7+.5*(k-1);a=t(t.Delay==delay,:);
 semilogy(a.EbNo,a.FloatBER,'o-','LineWidth',1.5);hold on;
 semilogy(a.EbNo,a.FixedBER,'s-','LineWidth',1.5);yline(1e-3,'k:');grid on;
 xlabel('E_b/N_0 (dB)');ylabel('BER');title(sprintf('%s: [2, %g] chip',char('B'+k),delay));
 legend({'浮点','选定定点方案','BER=10^{-3}'},'Location','southwest','FontName','Noto Sans CJK SC');
end
exportgraphics(f,fullfile(base,'selected-ber.png'),'Resolution',160);close(f);
end
