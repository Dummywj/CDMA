function export_link(folder, widths)
% Generate reference values via the production chain. Do not model the RTL here.
if nargin<2, widths=[6 2 4 3 4 4 8]; end
root=fileparts(fileparts(fileparts(fileparts(mfilename('fullpath')))));
addpath(fullfile(root,'matlab','syncrake'),fullfile(root,'matlab','fixed'));
for channel=1:2
    assignin('base','cfg',struct());
    config=init_syncrake(struct('shaping',true,'searcherMode','hw','seed',1,...
        'noiseSeedOffset',2,'EbNoDb',2,'pathDelays',[2;7+(channel-1)/2]));
    preset=fixed_quant_config('selected',widths);
    names=fieldnames(preset);
    for k=1:numel(names),config.(names{k})=preset.(names{k});end
    config=fixed_config(config);
    nodes=fixed_batch(config,0,true);
    target=fullfile(folder,char('C'+channel-1));
    if ~exist(target,'dir'),mkdir(target);end
    write_complex('channel',floor(real(nodes.channel)*2^24)+1i*floor(imag(nodes.channel)*2^24),40);
    write_complex('mf',nodes.mf*2^widths(3),8+widths(3));
    write_complex('tx',nodes.txFIR*256,10);
    pn=short_pn();
    put('pn',2*(real(pn)<0)+(imag(pn)<0));
    put('payload',nodes.bits);put('decoded',nodes.decoded);
    put('coeff',mod(round(config.matchFilterTaps*1024),2048));
    put('soft',mod(nodes.soft*2^preset.fx.nodes.soft_out.F,2^preset.fx.nodes.soft_out.W));
end
    function write_complex(name,x,w)
        put([name '_re'],mod(real(x),2^w));put([name '_im'],mod(imag(x),2^w));
    end
    function put(name,x)
        assert(all(x(:)==fix(x(:))));
        f=fopen(fullfile(target,[name '.hex']),'w');assert(f>=0);
        handle=onCleanup(@()fclose(f)); %#ok<NASGU>
        fprintf(f,'%x\n',uint64(x(:)));
    end
end
