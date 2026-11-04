function theory = compare_ber_theory()
% Compare measured BER curves with Q-function based theoretical references.
% Usage: addpath('matlab/syncrake'); compare_ber_theory;
root = fileparts(mfilename('fullpath'));
addpath(root);
resultRoot = fullfile(fileparts(fileparts(root)),'results');
resultDir = fullfile(resultRoot,'syncrake');
baseline = readtable(fullfile(resultRoot,'baseline','ber.csv'));
rake = readtable(fullfile(resultDir,'ber.csv'));
sharedFile = fullfile(resultDir,'ber_sharedseed.csv');
hasShared = isfile(sharedFile);
if hasShared, shared = readtable(sharedFile); end

assignin('base','cfg',struct());
cfg = init_syncrake();
ebno = (-4:0.05:8).';
ebnoLin = 10.^(ebno/10);
rate = 1/2;
spectrum = distspec(cfg.trellis,8);
% Ideal MRC collects the energy of both paths; Eb is defined on the first path.
rakeGainDb = 10*log10(sum(abs(cfg.pathGains).^2)/abs(cfg.pathGains(1))^2);

uncoded = qfunc(sqrt(2*ebnoLin));
convBound = clip_bound(bercoding(ebno.','conv','soft',rate,spectrum).');
rakeBound = clip_bound(bercoding((ebno+rakeGainDb).','conv','soft',rate,spectrum).');
theory = table(ebno,uncoded,convBound,rakeBound,'VariableNames', ...
    {'EbNo_dB','UncodedBPSK','ConvSoftBound','TwoPathMRCBound'});
writetable(theory,fullfile(resultDir,'theory.csv'));

% Eb/N0 required for selected BER targets, linearly interpolated in log10(BER).
targets = [1e-2;1e-3;1e-4];
names = {'UncodedBPSK','ConvSoftBound','TwoPathMRCBound','Baseline','SyncRake'};
required = [required_ebno(ebno,uncoded,targets), ...
    required_ebno(ebno,convBound,targets), ...
    required_ebno(ebno,rakeBound,targets), ...
    required_ebno(baseline.EbNo_dB,baseline.BER,targets), ...
    required_ebno(rake.EbNo_dB,rake.BER,targets)];
if hasShared
    names{end+1} = 'SyncRakeSharedSeed';
    required(:,end+1) = required_ebno(shared.EbNo_dB,shared.BER,targets);
end
gap = array2table([targets,required],'VariableNames',[{'TargetBER'},names]);
writetable(gap,fullfile(resultDir,'theory_gap.csv'));
disp(gap);

fig = figure('Visible','off','Color','white','Position',[100 100 1200 760]);
semilogy(ebno,uncoded,'k--','LineWidth',1.4,'DisplayName','未编码 BPSK  Q(\surd(2E_b/N_0))');
hold on;
semilogy(ebno,convBound,'-','Color',[0.85 0.33 0.10],'LineWidth',1.6, ...
    'DisplayName','卷积码软判决并联上界（单径）');
semilogy(ebno,rakeBound,'-','Color',[0.47 0.67 0.19],'LineWidth',1.6, ...
    'DisplayName',sprintf('两径理想 MRC 上界（左移 %.2f dB）',rakeGainDb));
semilogy(baseline.EbNo_dB,nan_zero(baseline.BER),'s-','Color',[0.49 0.18 0.56], ...
    'LineWidth',1.2,'MarkerSize',5,'DisplayName','单径基线实测（每点 1000 批）');
if hasShared
    semilogy(shared.EbNo_dB,nan_zero(shared.BER),'x:','Color',[0.5 0.5 0.5], ...
        'LineWidth',1.0,'MarkerSize',6,'DisplayName','两径 Rake 实测（修正前，每点 100 批）');
end
semilogy(rake.EbNo_dB,nan_zero(rake.BER),'o-','Color',[0 0.45 0.74], ...
    'LineWidth',1.6,'MarkerSize',5,'DisplayName','两径 Rake 实测（修正后，每点 1000 批）');
hold off;
grid on; grid minor;
xlabel('业务有效数据位 E_b/N_0 (dB)');
ylabel('误码率 BER');
title('实测 BER 与 Q 函数理论参照');
legend('Location','southwest');
xlim([min(ebno),max(ebno)]);
ylim([1e-6,1]);
set(gca,'FontName','Microsoft YaHei','FontSize',12);
exportgraphics(fig,fullfile(resultDir,'theory.png'),'Resolution',150);
close(fig);
fprintf('Theory comparison saved to %s\n',resultDir);
end

function p = clip_bound(p)
% The union bound diverges at low Eb/N0; BER cannot exceed 0.5.
p = min(p,0.5);
end

function y = nan_zero(y)
% Zero-error points are not plotted on a log axis.
y(y<=0) = NaN;
end

function x = required_ebno(ebno,ber,targets)
x = nan(size(targets));
ebno = ebno(:); ber = ber(:);
for k = 1:numel(targets)
    idx = find(ber(1:end-1) >= targets(k) & ber(2:end) < targets(k) & ber(2:end) > 0,1);
    if isempty(idx), continue; end
    l1 = log10(ber(idx)); l2 = log10(ber(idx+1));
    x(k) = ebno(idx) + (log10(targets(k))-l1)/(l2-l1)*(ebno(idx+1)-ebno(idx));
end
end
