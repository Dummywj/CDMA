function t = vit_trellis_tables()
%VIT_TRELLIS_TABLES K=9, rate 1/2, octal generators 753 and 561.
persistent tables
if isempty(tables)
    pred = zeros(256,2); out = zeros(256,2);
    taps = [491 369];
    for s = 0:255
        for u = 0:1
            ns = floor(s/2)+128*u;
            reg = s+256*u;
            bits = zeros(1,2);
            for j = 1:2
                bits(j) = mod(sum(bitget(bitand(reg,taps(j)),1:9)),2);
            end
            p = mod(s,2)+1;
            pred(ns+1,p) = s+1;
            out(ns+1,p) = 2*bits(1)+bits(2)+1;
        end
    end
    tables = struct('pred',pred,'out',out,'input',floor((0:255)'/128));
end
t = tables;
end
