function plot_agc_adc_loading(outPng)
%PLOT_AGC_ADC_LOADING SQNR of a 5-bit ADC versus Gaussian input level.
% ADC codes are -16..15 (round to nearest, saturate).  The input is one
% real Gaussian component with RMS sigma in code units.  The error is
% integrated numerically and split into granular and clipping parts.
% Usage (from repo root):
%   matlab -batch "addpath scripts; plot_agc_adc_loading" -singleCompThread
if nargin < 1
    outPng = fullfile(fileparts(mfilename('fullpath')),'..','docs','pic', ...
        'agc-adc-loading.png');
end
lo = -16; hi = 15; fullScale = 16;
backoff = linspace(0,30,601);              % dB below full scale
sigma = fullScale*10.^(-backoff/20);
x = linspace(-200,200,800001);             % fine grid in code units
q = min(max(round(x),lo),hi);
e2 = (x-q).^2;
inside = x >= lo-0.5 & x < hi+0.5;
eg = zeros(size(sigma)); ec = eg; pclip = eg;
for k = 1:numel(sigma)
    p = exp(-x.^2/(2*sigma(k)^2));
    p = p/trapz(x,p);
    eg(k) = trapz(x,e2.*p.*inside);
    ec(k) = trapz(x,e2.*p.*~inside);
    pclip(k) = trapz(x,p.*~inside);
end
sqnr = 10*log10(sigma.^2./(eg+ec));
sqnrGran = 10*log10(sigma.^2./eg);
sqnrClip = 10*log10(sigma.^2./max(ec,realmin));
[best,ib] = max(sqnr);

% Project operating point: 40 code^2 over I+Q, i.e. 20 code^2 per component.
sigT = sqrt(20);
boT = 20*log10(fullScale/sigT);
sqT = interp1(backoff,sqnr,boT);
pcT = interp1(backoff,pclip,boT);

fprintf('optimum: backoff %.2f dB, sigma %.2f codes, SQNR %.2f dB\n', ...
    backoff(ib),sigma(ib),best);
fprintf('target : backoff %.2f dB, sigma %.2f codes, SQNR %.2f dB, clip %.4f%%\n', ...
    boT,sigT,sqT,100*pcT);

font = 'Noto Sans CJK SC';
f = figure('Visible','off','Color','w','Position',[100 100 900 540]);
ax = axes(f); hold(ax,'on'); box(ax,'on'); grid(ax,'on');
c1 = [0.15 0.29 0.39]; c2 = [0.26 0.54 0.53]; c3 = [0.77 0.55 0.11];
plot(ax,backoff,sqnrGran,'--','Color',c2,'LineWidth',1.6);
plot(ax,backoff,sqnrClip,'--','Color',c3,'LineWidth',1.6);
plot(ax,backoff,sqnr,'-','Color',c1,'LineWidth',2.6);
plot(ax,backoff(ib),best,'o','MarkerSize',8,'MarkerFaceColor',c1,'Color',c1);
plot(ax,boT,sqT,'s','MarkerSize',8,'MarkerFaceColor',c3,'Color',c3);
xlim(ax,[0 30]); ylim(ax,[0 40]);
set(ax,'FontName',font,'FontSize',12);
xlabel(ax,'回退量：满量程 16 code 相对每路 RMS 的 dB 数（越往右输入越小）','FontName',font);
ylabel(ax,'SQNR (dB)','FontName',font);
% Labels sit in the empty area above the curve, joined to their markers.
plot(ax,[backoff(ib) 12],[best 31],'-','Color',c1,'LineWidth',0.8);
plot(ax,[boT 12],[sqT 28],'-','Color',c3,'LineWidth',0.8);
text(ax,12.2,31,sprintf('最优点：回退 %.1f dB，RMS %.1f code，SQNR %.1f dB', ...
    backoff(ib),sigma(ib),best),'FontName',font,'FontSize',11,'Color',c1);
text(ax,12.2,28,sprintf('示例目标点：RMS %.2f code，回退 %.1f dB，SQNR %.1f dB', ...
    sigT,boT,sqT),'FontName',font,'FontSize',11,'Color',[0.55 0.38 0.05]);
text(ax,1.0,4,{'削峰区','（过载失真主导）'},'FontName',font,'FontSize',12,'Color',c3);
text(ax,16,6,{'颗粒噪声区','（量化台阶主导）'},'FontName',font,'FontSize',12,'Color',c2);
% Hand-drawn legend: MATLAB mis-measures CJK text width in legend boxes.
legY = [38 35.8 33.6];
legS = {'--','--','-'}; legC = {c2,c3,c1}; legW = [1.6 1.6 2.6];
legT = {'仅计量化台阶噪声','仅计削峰失真','总 SQNR'};
for k = 1:3
    plot(ax,[20.2 22.2],legY(k)*[1 1],legS{k},'Color',legC{k},'LineWidth',legW(k));
    text(ax,22.6,legY(k),legT{k},'FontName',font,'FontSize',11,'Color',[0.1 0.19 0.26]);
end
exportgraphics(f,outPng,'Resolution',150);
close(f);
fprintf('wrote %s\n',outPng);
end
