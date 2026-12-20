function [bits,out]=lr_tail(z,h,active,perm,R,opt)
% Replay from the rounded traffic shift and the pilot estimate.
coef=castq((1/sqrt(2))/(1/sqrt(R)),opt.coef);
zr=castq(real(z)*coef,opt.sym);
zi=castq(imag(z)*coef,opt.sym);
w=castq(zr.*real(h)+zi.*imag(h),opt.weight);
m=castq(castq(w(:,1,:),opt.mrc)+w(:,2,:),opt.mrc);
m=reshape(m,384,[]);
[pre,clipPre]=castq(m,opt.pre);
restored=zeros(size(pre));
restored(perm,:)=pre;
rep=zeros(384/R,size(m,2));
clipRep=0;
if R>1
    for i=1:R
        [rep,c]=castq(rep+restored(i:R:end,:),opt.rep);
        clipRep=clipRep+c;
    end
    scaled=rep*2^(-opt.down);
    if isfield(opt,'gain') && opt.gain~=0
        if opt.gain>0
            scaled=rep*(opt.gain/8);
        else
            h0=-opt.gain/512;
            scaled=(rep+max(-h0,min(rep,h0)))/2;
        end
    end
    [combined,clipPost]=castq(scaled,opt.post);
else
    combined=restored;
    rep=combined;
    clipPost=0;
end
v=opt.vit;
bits=lr_vit(combined,v);
bits(:,~active)=0;
if nargout>1
    L=2^v(1)-1;
    raw=floor((L/2-combined*2^v(2))+.5);
    code=max(0,min(raw,L));
    out=struct('coef',coef,'pre',pre,'rep',rep,'post',combined,'code',code, ...
        'z',complex(zr,zi),'w',w,'m',m,'clip',[clipPre clipRep clipPost nnz(raw<0|raw>L)], ...
        'rails',nnz(code==0|code==L));
end
end

function [y,n]=castq(x,f)
q=floor(x*2^f(2)+.5);
a=2^(f(1)-1);
y=min(a-1,max(-a,q))*2^(-f(2));
if nargout>1, n=nnz(q< -a|q>=a); end
end
