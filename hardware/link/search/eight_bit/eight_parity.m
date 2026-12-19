function eight_parity(table,mode)
root=fileparts(fileparts(fileparts(fileparts(fileparts(mfilename('fullpath'))))));
addpath(fullfile(root,'matlab/link_fx'),fullfile(root,'matlab/link_noise'), ...
        fullfile(root,'results/link-verify/fast'),fullfile(root,'hardware/link/search/bisect_extreme'), ...
        fullfile(root,'results/link-search/bisect_extreme/fast'),fullfile(root,'results/link-8bit/model'));
delays=[0 7 7.5 7.5];
if mode==1, delays=0; end
for k=1:numel(delays)
    delay=delays(k);
    opts=struct('trafficRate',9600,'startupFrames',2,'measureFrames',2, ...
        'seed',70301025,'allFixed',true,'runGenie',false,'hwFriendly',true, ...
        'recordSoftAll',true,'recordProbes',true,'widthTable',table, ...
        'channelMode','awgn','EbNoDb',2.512);
    if delay
        opts.channelMode='quasi_static';
        opts.pathDelays=[2;delay];
        opts.pathPowers=[1;.36];
        opts.staticH=[.21+.04i;-.11+.14i];
        opts.EbNoDb=15.167+.017*(delay==7.5);
        if k==4, opts.staticH=[2+.1i;1-.4i]; end
    end
    cfg=eight_config(opts);
    fields={'softAllStore','txBitsMeasStore','trackFrameErrors','probes', ...
        'agcGainBlocksDb','fingerDelaysTrace','fingerActiveTrace'};
    fx_log_reset();
    ref=eight_ref(cfg);
    over=fx_report();
    disp(over(over.Count>0,:));
    if k==4, assert(any(over.Count>0 & ~startsWith(over.Node,'vit.'))); end
    if mode==0
        fx_log_reset();
        gold=link_fx_run(cfg);
        for f=fields, assert(isequaln(ref.(f{1}),gold.(f{1})),f{1}); end
    end
    fx_log_reset();
    fast=eight_run(cfg);
    for f=fields, assert(isequaln(ref.(f{1}),fast.(f{1})),f{1}); end
    fprintf('PASS %s mode=%d test=%d delay=%g\n',table,mode,k,delay);
end
end
