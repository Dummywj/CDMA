function y=eight_sum(x,fmt,name,n,cfg)
if cfg.exp.convergent
    fmt.round='convergent';
end
if n
    p=fx_fmt(8,cfg.exp.partialF,'round',fmt.round);
    z=fx_acc(reshape(x,n,[]),p,[name '.partial'],1);
    x=reshape(z,64/n,[]);
end
y=fx_acc(x,fmt,name,1);
end
