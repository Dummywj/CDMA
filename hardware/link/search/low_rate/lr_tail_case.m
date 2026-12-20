function lr_tail_case(file)
% Replay the specific upper-tail call reported in L0 with the same channel.
lr_paths();
t=jsondecode(fileread(file));
plan=qs_strat_sample([1;.36],t.base,t.edges,t.counts,t.seed);
opt=struct('trafficRate',2400,'startupFrames',5,'measureFrames',10, ...
    'allFixed',true,'hwFriendly',true,'widthTable',t.table,'runGenie',false, ...
    'EbNoDb',t.base+t.offset,'seed',t.seed+t.call,'channelMode','quasi_static', ...
    'pathPowers',[1;.36],'pathDelays',[2;7],'staticH',plan.hCalls(t.call,:).');
cfg=eight_config(opt);
fx_log_reset();
a=lr_front(cfg);
result=struct('channel_re',real(opt.staticH),'channel_im',imag(opt.staticH), ...
    'active',a.fingerActiveTrace,'delays',a.fingerDelaysTrace);
for i=1:numel(t.options)
    [bits,out]=lr_tail(a.z,a.h,a.active,cfg.trafficPermutation,4,t.options(i));
    [b,f]=find(bits~=a.tx);
    result.runs(i)=struct('errors',numel(f),'frame',f,'position',b,'clips',out.clip, ...
        'rails',out.rails,'raw_rms',sqrt(mean(out.rep(:).^2)));
end
assert(result.runs(1).errors==1);
fid=fopen(t.output,'w'); fprintf(fid,'%s\n',jsonencode(result)); fclose(fid);
end
