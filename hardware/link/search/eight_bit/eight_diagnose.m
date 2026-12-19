function eight_diagnose(table,node,outfile)
addpath('matlab/link_fx');
global probe_name probe_stats
probe_name=node;
result=struct();
for k=1:2
    opts=struct('trafficRate',9600,'startupFrames',2,'measureFrames',2, ...
        'seed',72133025,'allFixed',true,'runGenie',false,'hwFriendly',true, ...
        'widthTable',table,'channelMode','awgn','EbNoDb',2.832);
    field='awgn';
    if k==2
        opts.channelMode='quasi_static';
        opts.pathDelays=[2;7.5];
        opts.pathPowers=[1;.36];
        opts.staticH=[1.6+.1i;.7-.4i];
        opts.EbNoDb=15.504;
        field='strong';
    end
    cfg=link_fx_config(opts);
    addpath('results/link-8bit/diagnostic-fixed');
    assert(contains(which('fx_add'),'diagnostic-fixed'));
    probe_stats=zeros(1,5);
    fx_log_reset();
    ref=link_fx_run(cfg);
    tab=fx_report();
    mask=tab.Node==node | startsWith(tab.Node,[node '.']);
    assert(any(mask),node);
    n=sum(tab.TotalSamples(mask));
    result.(field)=struct('total',n,'saturated',sum(tab.Count(mask)), ...
        'logged',probe_stats(1),'mean_lsb',probe_stats(2)/n, ...
        'rms_lsb',sqrt(probe_stats(3)/n),'ties',probe_stats(4),'clipped_lsb',probe_stats(5)/n, ...
        'active',nnz(any(ref.fingerActiveTrace,2)),'final_gain',ref.agcFinalGainDb);
end
fid=fopen(outfile,'w');
assert(fid>=0);
fprintf(fid,'%s\n',jsonencode(result));
fclose(fid);
end
