function lr_worker(schedule)
lr_paths();
jobs=jsondecode(fileread(schedule));
for j=1:numel(jobs)
    t=jobs(j);
    if isfile(t.output), continue; end
    started=tic;
    opts=struct('trafficRate',t.rate,'startupFrames',5,'measureFrames',t.frames, ...
        'allFixed',true,'hwFriendly',true,'widthTable',t.table,'runGenie',false, ...
        'EbNoDb',t.base+t.offset,'seed',t.seed,'channelMode','awgn');
    if t.delay
        opts.channelMode='quasi_static';
        opts.pathPowers=[1;0.36];
        opts.pathDelays=[2;t.delay];
        plan=qs_strat_sample(opts.pathPowers,t.base,t.edges,t.counts,t.seed);
        calls=plan.totalCalls;
        weights=plan.weights;
        stratum=plan.stratumIdx(:);
    else
        calls=1;
        weights=1;
        stratum=ones(t.frames,1);
    end
    cfg=eight_config(opts);
    total=calls*t.frames;
    z=complex(zeros(384,2,total)); h=z;
    tx=zeros(cfg.payloadPerFrame,total);
    active=false(1,total);
    for k=1:calls
        if t.delay
            cfg.staticH=plan.hCalls(k,:).';
            cfg.seed=t.seed+k;
        end
        fx_log_reset();
        a=lr_front(cfg);
        idx=(k-1)*t.frames+(1:t.frames);
        z(:,:,idx)=a.z; h(:,:,idx)=a.h;
        tx(:,idx)=a.tx; active(idx)=a.active;
    end
    errors=zeros(numel(stratum),numel(t.options));
    for k=1:numel(t.options)
        decoded=lr_tail(z,h,active,cfg.trafficPermutation,cfg.rateRepetition,t.options(k));
        err=sum(decoded~=tx,1);
        if t.delay, err=sum(reshape(err,t.frames,calls),1); end
        errors(:,k)=err(:);
    end
    bits=ones(numel(stratum),1)*cfg.payloadPerFrame*(1+(t.frames-1)*(t.delay>0));
    data=struct('errors',errors,'bits',bits,'stratum',stratum,'weights',weights, ...
        'active',sum(reshape(active,t.frames,calls),1),'calls',calls,'seconds',toc(started));
    if t.capture
        perm=cfg.trafficPermutation;
        path=[t.output '.mat'];
        save(path,'z','h','tx','active','perm','-v6');
    end
    tmp=[tempname(fileparts(t.output)) '.json'];
    fid=fopen(tmp,'w'); assert(fid>=0); fprintf(fid,'%s\n',jsonencode(data)); fclose(fid);
    movefile(tmp,t.output,'f');
    fprintf('%s %.2f\n',t.output,toc(started));
end
end
