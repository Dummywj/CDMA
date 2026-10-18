function plot_syncrake_ber(results, resultDir)
% Plot measured BER for the synchronization and Rake model.
if nargin < 2
    resultDir = fileparts(mfilename('fullpath'));
end
fig = figure('Visible','off','Color','white','Position',[100 100 1200 760]);
semilogy(results.EbNo_dB,results.BER,'o-','LineWidth',1.6, ...
    'MarkerSize',6,'DisplayName','两径 Rake BER');
grid on; grid minor;
xlabel('业务有效数据位 E_b/N_0 (dB)');
ylabel('误码率 BER');
title('两径 AWGN / 同步信道 / 导频信道估计 / 双 Finger Rake');
legend('Location','southwest');
xlim([min(results.EbNo_dB),max(results.EbNo_dB)]);
ylim([1e-6,1]);
set(gca,'FontName','Microsoft YaHei','FontSize',12);
exportgraphics(fig,fullfile(resultDir,'ber.png'),'Resolution',150);
close(fig);
end
