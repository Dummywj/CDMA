function results = verify_vit(frames)
%VERIFY_VIT Reproducible decoder regression and BER/width characterization.
% Default is the acceptance run; smaller runs are smoke tests only.
if nargin<1, frames=2000; end
validateattributes(frames,{'double'},{'scalar','integer','positive'});
rng(753561,'twister'); fx_log_reset();
trellis=poly2trellis(9,[753 561]);
results=struct('frames',frames,'seed',753561,'version',version);
[bits,rx]=samples(frames,inf,trellis);
assert(isequal(vit_decode(rx),bits));
for q=[3 4]
    c=struct('mode','fixed','q',q,'scale',2^(q-3),'metricWidth',q+6);
    a=vit_decode(rx,c); c.normalization='modulo'; b=vit_decode(rx,c);
    assert(isequal(a,b) && isequal(a,bits));
end
fprintf('Noiseless: %d frames, float/q3/q4 and both normalizations PASS\n',frames);
[~,rx]=samples(frames,linspace(-2,6,frames),trellis);
a=vit_decode(rx); reference=zeros(size(a));
for f=1:frames
    reference(:,f)=vitdec(rx(:,f),trellis,40,'trunc','unquant');
end
assert(isequal(a,reference),'Float reference mismatch.');
fprintf('Float vs vitdec: %d frames across -2..6 dB, 0 differing bits\n',frames);
results.softMismatch=zeros(2,1);
for q=[3 4]
    L=2^q-1; z=fx_quant(L/2-2^(q-3)*rx,fx_fmt(q,0,'signed',false),'verify.soft');
    c=struct('mode','fixed','q',q,'input','quantized','metricWidth',q+6);
    [a,info]=vit_decode(z,c);
    for f=1:frames
        reference(:,f)=vitdec(z(:,f),trellis,40,'trunc','soft',q);
    end
    results.softMismatch(q-2)=nnz(a~=reference);
    assert(isequal(a,reference),'Quantized reference mismatch.');
    c.normalization='modulo'; b=vit_decode(z,c);
    assert(isequal(a,b),'Normalization mismatch.');
    fprintf('Soft q=%d: %d frames, 0 differing bits, ACS ties=%d, modulo identical\n',q,frames,sum(info.acsTies));
end
% Exercise exact ties explicitly, including the all-erasure float input.
for depth=[1 8 40 192]
    z=zeros(384,1); c=struct('depth',depth);
    assert(isequal(vit_decode(z,c),vitdec(z,trellis,depth,'trunc','unquant')));
end
results.ber=zeros(3,6); results.errors=zeros(3,6);
results.q=[2:6 inf]; results.ebno=[1 2 3];
for e=1:3
    [bits,rx]=samples(frames,e,trellis);
    for col=1:6
        q=results.q(col);
        if isinf(q)
            c=struct();
        else
            c=struct('mode','fixed','q',q,'scale',2^(q-3),'metricWidth',q+6);
        end
        decoded=vit_decode(rx,c);
        results.errors(e,col)=nnz(decoded~=bits);
        results.ber(e,col)=results.errors(e,col)/numel(bits);
        fprintf('BER Eb/N0=%d q=%g: %d/%d = %.8g\n',e,q,results.errors(e,col),numel(bits),results.ber(e,col));
    end
end
[bits,rx]=samples(frames,2,trellis);
c=struct('mode','fixed','q',4,'scale',2,'metricWidth',12);
a=vit_decode(rx,c);
results.width=zeros(7,5); results.widthOverflow=zeros(7,2);
for w=4:10
    row=w-3; c.metricWidth=w; fx_log_reset();
    c.normalization='minimum'; b=vit_decode(rx,c); logMinimum=fx_report();
    fx_log_reset(); c.normalization='modulo'; d=vit_decode(rx,c); logModulo=fx_report();
    results.widthOverflow(row,:)=[sum(logMinimum.Count(logMinimum.Node=="vit.path")) ...
        sum(logModulo.Count(logModulo.Node=="vit.path"))];
    results.width(row,:)=[w nnz(b~=a) nnz(d~=a) nnz(b~=bits)/numel(bits) nnz(d~=bits)/numel(bits)];
    if w>=10, assert(isequal(a,b) && isequal(a,d)); end
    fprintf('Width=%d: minimum differences=%d modulo differences=%d BER %.8g %.8g\n',results.width(row,:));
    if w==10
        assert(all(logMinimum.Count(logMinimum.Node=="vit.path")==0));
    end
end
assert(results.widthOverflow(1,1)>0 && results.widthOverflow(end,2)>0);
results.log=fx_report();
files={'vit_decode.m','vit_trellis_tables.m','verify_vit.m'};
for j=1:numel(files)
    issues=checkcode(fullfile(fileparts(mfilename('fullpath')),files{j}),'-id');
    assert(isempty(issues),'Code Analyzer findings in %s.',files{j});
end
fprintf('Code Analyzer: 0 issues; verify_vit PASS (%d frames/point)\n',frames);
end

function [bits,rx]=samples(frames,ebno,t)
bits=randi([0 1],192,frames); coded=zeros(384,frames);
for f=1:frames, coded(:,f)=convenc(bits(:,f),t); end
% Unit-energy BPSK and rate 1/2: sigma^2 = 1/(2 R Eb/N0).
rx=1-2*coded+randn(size(coded)).*10.^(-ebno/20);
end
