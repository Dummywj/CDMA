function quick_screen(widthJson, outMat, nFrames)
% Quick paired BER screen of a candidate width table vs wide_f1 baseline.
% Usage: quick_screen('cand.json', 'out.mat', 600)
if nargin < 3, nFrames = 600; end
root = fileparts(fileparts(fileparts(fileparts(fileparts(mfilename('fullpath'))))));
fx = fullfile(root, 'matlab', 'link_fx');
addpath(fx, fullfile(fx, '..', 'link'), fullfile(fx, '..', 'syncrake'), fullfile(fx, '..', 'fixed'));
jobs = f1_awgn_plan();
sel = find(strcmp({jobs.curve}, 'awgn_9600') & ismember([jobs.EbNoDb], [2.0 2.5]));
res = struct('EbNoDb', {}, 'ber', {}, 'overflows', {}, 'frameErrors', {});
for k = 1:numel(sel)
    ov = jobs(sel(k)).overrides;
    ov.measureFrames = nFrames; ov.hwFriendly = true; ov.allFixed = true;
    ov.widthTable = widthJson;
    fx_log_reset();
    o = link_fx_run(link_fx_config(ov));
    rep = fx_report();
    res(k).EbNoDb = ov.EbNoDb;
    res(k).ber = o.trackBer;
    res(k).overflows = sum(rep.Count);
    res(k).frameErrors = o.trackFrameErrors;
    fprintf('%s  %.2f dB  BER=%.4e  ovf=%d\n', widthJson, ov.EbNoDb, o.trackBer, res(k).overflows);
end
save(outMat, 'res', 'widthJson');
end
