function analysis = plot_syncrake_peak_bias()
% Plot stored per-batch profiles and summarize the coherent-path mechanism.
root=fileparts(mfilename('fullpath')); repo=fileparts(fileparts(root));
dest=fullfile(repo,'results','syncrake-shaping','review-timing');
saved=load(fullfile(dest,'diagnostic.mat')); runs=saved.report;
components=readtable(fullfile(dest,'components.csv'));
summary=readtable(fullfile(dest,'summary.csv'));
decisionRows={};
for keyCell=fieldnames(runs).'
    key=keyCell{1}; parts=strsplit(key,'_'); run=runs.(key);
    errors=run.meta(2:3,:)-run.cfg.pathDelaySamples;
    for b=1:size(run.meta,2)
        decisionRows(end+1,:)={parts{1},parts{2},b-1,run.meta(1,b), ...
            run.meta(2,b),run.meta(3,b),errors(1,b),errors(2,b), ...
            abs(run.correlation(7,b))-abs(run.correlation(8,b)), ...
            abs(run.cleanCorrelation(7,b))-abs(run.cleanCorrelation(8,b))}; %#ok<AGROW>
    end
end
writetable(cell2table(decisionRows,'VariableNames',{'Case','Condition','Batch', ...
    'Lock','Path1Delay_samples','Path2Delay_samples','Path1Error_samples', ...
    'Path2Error_samples','EarlyMinusTrue','CleanEarlyMinusTrue'}), ...
    fullfile(dest,'batch-decisions.csv'));
analysisRows={};
fig=figure('Visible','off','Color','white','Position',[100 100 1500 1050]);
for c=1:2
    name=char('B'+c); noisy=runs.([name '_6dB']); clean=runs.([name '_noiseless']);
    truth=noisy.cfg.pathDelaySamples;
    bad=find(noisy.meta(3,:)==truth(2)-1 & noisy.meta(2,:)==truth(1),1);
    good=find(all(noisy.meta(2:3,:)==truth,1),1);
    assert(~isempty(bad) && ~isempty(good));
    row=summary(strcmp(summary.Case,name) & strcmp(summary.Condition,'6dB'),:);
    gap=abs(noisy.cleanCorrelation(7,:))-abs(noisy.cleanCorrelation(8,:));
    combinedSD=sqrt(row.CleanEarlyMinusTrueSD^2+row.PredictedNoiseDifferenceSD^2);
    predictedEarly=0.5*erfc(-mean(gap)/(sqrt(2)*combinedSD));
    sync=components(strcmp(components.Case,name) & strcmp(components.Component,'SyncBoth'),:);
    pilot=components(strcmp(components.Case,name) & strcmp(components.Component,'PilotBoth'),:);
    zSync=complex(sync.CorrReal,sync.CorrImag); zPilot=complex(pilot.CorrReal,pilot.CorrImag);
    syncGap=abs(zSync(truth(2)))-abs(zSync(truth(2)+1));
    deterministicGap=abs(zSync(truth(2))+zPilot(truth(2)))- ...
        abs(zSync(truth(2)+1)+zPilot(truth(2)+1));
    analysisRows(end+1,:)={name,mean(noisy.energyGain),syncGap,deterministicGap, ...
        mean(gap),std(gap),mean(gap>0),predictedEarly,row.Path2EarlyOneRate, ...
        row.RadialNoiseDifferenceSD,row.PredictedNoiseDifferenceSD,good-1,bad-1}; %#ok<AGROW>
    for p=1:2
        subplot(2,2,2*(p-1)+c); offsets=-2:2; indices=(p-1)*5+(1:5);
        componentName='SyncStrongOnly'; if p==2, componentName='SyncWeakOnly'; end
        isolated=components(strcmp(components.Case,name) & ...
            strcmp(components.Component,componentName),:);
        ii=truth(p)+offsets+1;
        plot(offsets,isolated.CorrMagnitude(ii),'--','Color',[0.2 0.65 0.3], ...
            'LineWidth',1.6,'DisplayName','单独该径：同步响应'); hold on;
        plot(offsets,sync.CorrMagnitude(ii),'k-','LineWidth',1.8, ...
            'DisplayName','两径同步相干叠加');
        plot(offsets,mean(abs(clean.correlation(indices,:)),2),'b--','LineWidth',1.3, ...
            'DisplayName','全部支路无噪声：100 批均值');
        plot(offsets,abs(noisy.correlation(indices,bad)),'o-', ...
            'Color',[0.85 0.3 0.1],'LineWidth',1.2,'MarkerSize',5, ...
            'DisplayName',sprintf('6 dB：弱径提前的批次 %d',bad-1));
        plot(offsets,abs(noisy.correlation(indices,good)),'x-', ...
            'Color',[0 0.6 0.7],'LineWidth',1.2,'MarkerSize',6, ...
            'DisplayName',sprintf('6 dB：时延正确的批次 %d',good-1));
        xline(0,'k:','HandleVisibility','off');
        grid on; xlim([-2 2]); xticks(-2:2);
        if p==1, ylim([0 1.3]); else, ylim([0 0.85]); end
        xlabel('相对物理径时延（接收样本；1 样本 = 1/4 chip）');
        ylabel('归一化复相关幅度 |z(\tau)|');
        title(sprintf('%s：第 %d 径，物理时延 %g chip',name,p,truth(p)/4));
        set(gca,'FontName','Microsoft YaHei','FontSize',10);
        if p==2
            legend('Location','southwest','FontSize',8,'Box','off');
            text(-1.9,0.8,sprintf('仅同步：|z(-1)|-|z(0)| = %+.6f',syncGap), ...
                'FontName','Microsoft YaHei','FontSize',10);
        end
        hold off;
    end
end
sgtitle('强径旁瓣与弱径主瓣相干叠加：相关峰不必位于物理射线时延', ...
    'FontName','Microsoft YaHei','FontSize',14,'FontWeight','bold');
exportgraphics(fig,fullfile(dest,'correlation-profiles.png'),'Resolution',160);
% MATLAB SVG export garbles mixed CJK/TeX text, so publish the PNG instead.
copyfile(fullfile(dest,'correlation-profiles.png'),fullfile(repo,'docs','pic','syncrake-peak-bias.png')); close(fig);
analysis=cell2table(analysisRows,'VariableNames',{'Case','ReceivedEnergyGain', ...
    'SyncOnlyEarlyMinusTrue','SyncPilotEarlyMinusTrue','AllBranchesCleanGapMean', ...
    'AllBranchesCleanGapSD','CleanEarlyBeatTrueRate1000','GaussianEarlyProbability', ...
    'MeasuredEarlyProbability','MeasuredRadialNoiseSD','PredictedRadialNoiseSD', ...
    'ExampleCorrectBatch','ExampleEarlyBatch'});
writetable(analysis,fullfile(dest,'mechanism.csv')); disp(analysis);
fprintf('Measured C/D received-energy difference: %.6f dB.\n', ...
    10*log10(analysis.ReceivedEnergyGain(1)/analysis.ReceivedEnergyGain(2)));
end
