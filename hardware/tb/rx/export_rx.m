function export_rx(folder, widths, force_integer_timing)
% Export the production fixed MATLAB receive stages for RTL replay.
if nargin<2, widths=[6 2 4 3 4 4 8]; end
if nargin<3, force_integer_timing=false; end
root=fileparts(fileparts(fileparts(fileparts(mfilename('fullpath')))));
addpath(fullfile(root,'matlab','syncrake'),fullfile(root,'matlab','fixed'));
preset=fixed_quant_config('selected',widths);
for test={'C','D','unlocked','one_path'}
    assignin('base','cfg',struct());
    switch test{1}
        case 'C'
            paths=[2;7]; gains=[1;0.6*exp(1j*.35)];
        case 'D'
            paths=[2;7.5]; gains=[1;0.6*exp(1j*.35)];
        otherwise
            paths=2; gains=1;
    end
    cfg=init_syncrake(struct('shaping',true,'searcherMode','hw','seed',1, ...
        'noiseSeedOffset',2,'EbNoDb',2,'pathDelays',paths,'pathGains',gains, ...
        'forceIntegerChipTiming',force_integer_timing));
    names=fieldnames(preset);
    for k=1:numel(names), cfg.(names{k})=preset.(names{k}); end
    cfg=fixed_config(cfg);
    if strcmp(test{1},'unlocked')
        nodes.mf=complex(zeros(cfg.rxSamples,1));
        [nodes.decision,nodes.metric]=fixed_search(nodes.mf,cfg);
        p=fixed_stage('PilotEstimate',[nodes.mf;nodes.decision],cfg);
        nodes.h=p(end-1:end);
        nodes.soft=fixed_stage('RakeTraffic',p,cfg);
        assert(nodes.decision(1)==0 && all(nodes.soft==0));
    else
        nodes=fixed_batch(cfg,0,false);
        if strcmp(test{1},'one_path')
            assert(nodes.decision(1)==1 && nodes.decision(2)==nodes.decision(3));
        end
    end
    target=fullfile(folder,test{1});
    if ~isfolder(target), mkdir(target); end
    mf=fixed_fmt(cfg,'mf.out',cfg.fx.signal);
    ph=fixed_fmt(cfg,'pilot.h',cfg.fx.signal);
    se=fixed_fmt(cfg,'search.energy',cfg.fx.energy);
    soft=fixed_fmt(cfg,'soft.out',cfg.fx.soft);
    pn=conj(short_pn());
    put('pn',2*(real(pn)<0)+(imag(pn)<0));
    put('mf_re',mod(real(nodes.mf)*2^mf.F,2^mf.W));
    put('mf_im',mod(imag(nodes.mf)*2^mf.F,2^mf.W));
    put('metric',nodes.metric*2^(se.F-22));
    put('decision',nodes.decision([1 2 3 6]));
    put('h',mod([real(nodes.h(1));imag(nodes.h(1));real(nodes.h(2));imag(nodes.h(2))]*2^ph.F,2^ph.W));
    put('soft',mod(nodes.soft*2^soft.F,2^soft.W));
    fprintf('%s lock=%d delays=[%d %d] strongest=%d\n',test{1},nodes.decision([1 2 3 6]));
end
    function put(name,x)
        assert(all(x(:)==fix(x(:))));
        f=fopen(fullfile(target,[name '.hex']),'w'); assert(f>=0);
        handle=onCleanup(@()fclose(f)); %#ok<NASGU>
        fprintf(f,'%x\n',uint64(x(:)));
    end
end
