function lr_parity(file)
lr_paths();
task=jsondecode(fileread(file));
delays=[0 7 7.5 7.5];
if isfield(task,'dump')
    fid=fopen(task.dump,'w'); assert(fid>=0);
    closeDump=onCleanup(@()fclose(fid));
end
for j=1:numel(task.cases)
    t=task.cases(j);
    for k=1:numel(delays)
        delay=delays(k);
        opts=struct('trafficRate',t.rate,'startupFrames',2,'measureFrames',2, ...
            'seed',70301025,'allFixed',true,'runGenie',false,'hwFriendly',true, ...
            'recordSoftAll',true,'recordProbes',true,'widthTable',task.table, ...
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
        orig=cfg;
        cfg.lr=t.opt;
        if t.rate~=9600
            cfg.vit.shift=t.opt.vit(2);
            cfg.vit.depth=t.opt.vit(5);
        end
        fx_log_reset();
        ref=lr_ref(cfg);
        over=fx_report();
        n=sum(over.Count(~startsWith(over.Node,'vit.')));
        fx_log_reset();
        a=lr_front(cfg);
        [bits,out]=lr_tail(a.z,a.h,a.active,cfg.trafficPermutation,cfg.rateRepetition,t.opt);
        assert(isequal(bits,ref.lr.allBits) && isequal(a.tx,ref.txBitsMeasStore),'bits');
        assert(isequal(ref.softAllStore,out.post),'post');
        assert(isequal(a.h,ref.lr.h),'h');
        for f={'z','w','m','pre','rep','code'}
            name=f{1};
            assert(isequal(out.(name),ref.lr.(name)),name);
        end
        for f={'agcGainBlocksDb','fingerDelaysTrace','fingerActiveTrace'}
            assert(isequaln(a.(f{1}),ref.(f{1})),f{1});
        end
        names=fieldnames(a.probes);
        for i=1:numel(names)
            name=names{i};
            assert(isequaln(a.probes.(name),ref.probes.(name)),name);
        end
        old=(t.rate==9600 || contains(file,'baseline-parity'));
        if old
            fx_log_reset();
            gold=eight_run(orig);
            for f={'softAllStore','txBitsMeasStore','trackFrameErrors','probes', ...
                    'agcGainBlocksDb','fingerDelaysTrace','fingerActiveTrace'}
                assert(isequaln(ref.(f{1}),gold.(f{1})),f{1});
            end
            [oldBits,oldOut]=lr_tail(a.z,a.h,a.active,cfg.trafficPermutation,cfg.rateRepetition,t.old);
            assert(isequal(oldBits,bits)&&isequal(oldOut,out));
        end
        if isfield(task,'dump')
            if t.rate==9600
                bypass=t.opt;
                bypass.down=1; bypass.gain=5;
                [same,bypassed]=lr_tail(a.z,a.h,a.active,cfg.trafficPermutation,1,bypass);
                assert(isequal(same,bits) && isequal(bypassed,out));
            end
            fwrite(fid,[a.tx(:);real(a.z(:));imag(a.z(:));real(a.h(:));imag(a.h(:)); ...
                real(out.z(:));imag(out.z(:));out.w(:);out.m(:);out.pre(:);out.rep(:); ...
                out.post(:);out.code(:);bits(:);a.agcGainBlocksDb(:);a.fingerDelaysTrace(:); ...
                a.fingerActiveTrace(:)],'double');
        end
        fprintf('PASS %d case=%d delay=%.1f old=%d clips=%d bits=%d soft=%d coef=%.10g\n', ...
            t.rate,k,delay,old,n,numel(bits),numel(out.post),out.coef);
    end
end
end
