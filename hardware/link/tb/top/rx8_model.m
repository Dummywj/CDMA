function rx8_model(name, stage)
% Compare the production model against the original snapshot and L3 reference.
root=fileparts(fileparts(fileparts(fileparts(fileparts(mfilename('fullpath'))))));
work=fullfile(root,'results','link-rx8');
widths=fullfile(root,'hardware','link','widths');
old=strcmp(stage,'gold');
if old
    model=fullfile(work,'original','link_fx');
else
    model=fullfile(root,'matlab','link_fx');
end
addpath(model);
if strcmp(name,'bisect_best')
    table=fullfile(widths,'search','qs015','bisect_best.json');
else
    table=fullfile(widths,[name '.json']);
end
experimental=old && ismember(string(name),["final_rx8","final_rx_lr"]);
if experimental
    addpath(fullfile(root,'hardware','link','search','eight_bit'), ...
        fullfile(root,'results','link-8bit','model'),fullfile(root,'results','link-low-rate','model'));
    if strcmp(name,'final_rx8'), ref='area40'; else, ref='final_rx'; end
    task=jsondecode(fileread(fullfile(root,'results','link-low-rate','repair-parity',[ref '.json'])));
    table=task.table;
end
outdir=fullfile(work,'model',stage,name);
if ~isfolder(outdir), mkdir(outdir); end
if ~experimental
    src=fileread(fullfile(model,'link_fx_run.m'));
    src=strrep(src,'function out = link_fx_run(cfg)','function out = rx8_probe(cfg)');
    anchor='softAllStore(:, mIdx) = softComb;';
    assert(count(src,anchor)==1);
    src=strrep(src,anchor,[anchor newline 'probe.allBits(:,mIdx)=decBits; probe.pre(:,mIdx)=soft;']);
    src=strrep(src,'out.softAllStore = softAllStore;','out.lr=probe; out.softAllStore = softAllStore;');
    fid=fopen(fullfile(outdir,'rx8_probe.m'),'w'); assert(fid>=0);
    fprintf(fid,'%s',src); fclose(fid);
    addpath(outdir);
end
delays=[0 7 7.5 7.5];
rates=[9600 4800 2400];
for j=1:3
    for k=1:4
        d=delays(k);
        opts=struct('trafficRate',rates(j),'startupFrames',2,'measureFrames',2, ...
            'seed',70301025,'allFixed',true,'hwFriendly',true,'runGenie',false, ...
            'recordSoftAll',true,'recordProbes',true,'widthTable',table, ...
            'channelMode','awgn','EbNoDb',2.512);
        if d
            opts.channelMode='quasi_static'; opts.pathDelays=[2;d]; opts.pathPowers=[1;.36];
            opts.staticH=[.21+.04i;-.11+.14i]; opts.EbNoDb=15.167+.017*(d==7.5);
            if k==4, opts.staticH=[2+.1i;1-.4i]; end
        end
        if experimental
            cfg=eight_config(opts);
            cfg.lr=task.cases(j).opt;
            assert(task.cases(j).rate==rates(j));
            cfg.vit.depth=cfg.lr.vit(5);
            fx_log_reset();
            a=lr_ref(cfg);
            code=a.lr.code;
        else
            cfg=link_fx_config(opts);
            fx_log_reset();
            a=rx8_probe(cfg);
            q=cfg.vit.q;
            code=fx_quant((2^q-1)/2-pow2(a.softAllStore,cfg.vit.shift),fx_fmt(q,0,'signed',false),'check');
        end
        fields={'agcGainBlocksDb','agcFinalGainDb','fingerDelaysTrace','fingerActiveTrace', ...
                'probes','softAllStore','txBitsMeasStore','trackFrameErrors'};
        data=struct('bits',a.lr.allBits,'pre',a.lr.pre,'code',code);
        for item=fields, data.(item{1})=a.(item{1}); end
        file=sprintf('%d_%d.mat',rates(j),k);
        if old
            save(fullfile(outdir,file),'data','-v6');
        else
            gold=load(fullfile(work,'model','gold',name,file));
            for item=fieldnames(data).'
                assert(isequaln(data.(item{1}),gold.data.(item{1})),'%s %s %s',name,file,item{1});
            end
        end
        fprintf('PASS,%s,%s,%d,%d,%d,%d,%d,%d\n',stage,name,rates(j),k, ...
                numel(data.pre),numel(code),numel(data.bits),numel(a.agcGainBlocksDb));
    end
end
end
