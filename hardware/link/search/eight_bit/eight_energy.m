function e=eight_energy(x,fmt,cfg)
switch cfg.exp.agcMode
    case 0
        e=fx_acc(x,fmt,'agc.acc',1,'fast');
    case 1
        e=fx_acc(fx_value(x.q(1:16:end),x.fmt),fmt,'agc.acc',1,'fast');
    case {2,3,4}
        f=1+(cfg.exp.agcMode==4);
        p=fx_acc(reshape(x,64/2^f,[]),fx_fmt(8,f),'agc.partial',1,'fast');
        inc=fx_shift(p,-4,fmt,'agc.segment');
        e=fx_acc(inc,fmt,'agc.acc',2,'fast');
    otherwise
        error('Unknown AGC mode');
end
end
