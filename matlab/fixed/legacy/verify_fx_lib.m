function verify_fx_lib()
%VERIFY_FX_LIB Deterministic hand cases and independent int64 reference checks.
fx_log_reset();
f = fx_fmt(8,6);
assert(fx_quant(0.785875640,f,'grid') == 0.78125);
assert(fx_quant(2.5,f,'sat') == 1.984375);
assert(fx_quant(-3,f,'sat') == -2);
r = fx_report();
k = r.Node == "sat";
assert(r.Count(k) == 2 && r.TotalSamples(k) == 2 && r.FirstOccurrence(k) == 1);
w = fx_fmt(8,6,'overflow','wrap');
assert(fx_quant(2.5,w) == -1.5);
f0 = fx_fmt(8,0);
assert(isequal(fx_quant([2.5,-2.5],f0),[3,-2]));
c = fx_fmt(8,0,'round','convergent');
assert(isequal(fx_quant([2.5,3.5,-2.5,-3.5],c),[2,4,-2,-4]));
assert(fx_mul(0.5,0.75,f) == 0.375);
assert(fx_cmul(0.5+0.25i,0.75-0.5i,f) == 0.5-0.0625i);
assert(fx_mul(0.5+0.25i,0.75-0.5i,f) == 0.5-0.0625i);
assert(fx_abs2(0.5+0.25i,f) == 0.3125);
assert(fx_add(0.5+0.25i,0.25-0.5i,f) == 0.75-0.25i);
assert(fx_sub(0.5+0.25i,0.25-0.5i,f) == 0.25+0.75i);
assert(isequal(fx_quant([3+4i,-3-4i],f),[1.984375+1.984375i,-2-2i]));
a = fx_fmt(3,0);
aw = fx_fmt(3,0,'overflow','wrap');
fx_log_reset();
assert(fx_acc([3,3,-3],a,'satacc') == 0);
assert(fx_acc([3,3,-3],aw,'wrapacc') == 3);
assert(fx_acc([3,3,-3],a,'fastsat',2,'fast') == 0);
r = fx_report();
assert(isequal(r.Count,[1;2;1]) && all(r.TotalSamples == 3));
assert(isequal(r.FirstOccurrence,[2;2;2]));
assert(fx_acc([0.5,0.5],a) == 2);
assert(fx_acc([0.5,0.5],a,'fastfrac',2,'fast') == 2);
u = fx_fmt(3,0,'signed',false);
uw = fx_fmt(3,0,'signed',false,'overflow','wrap');
assert(isequal(fx_quant([-1,7,8],u),[0,7,7]));
assert(isequal(fx_quant([-1,7,8],uw),[7,7,0]));
assert(isequal(fx_shift([-3,3],-1,fx_fmt(8,0,'round','floor')),[-2,1]));
assert(isequal(fx_shift([-3,3],-1,f0),[-1,2]));
assert(fx_shift(0.5,2,f) == 1.984375);
assert(isequal(fx_add([1;2],[1,2],f0),[2,3;3,4]));
assert(isequal(fx_acc(zeros(0,3),f,'empty',1),zeros(1,3)));
assert(isequal(fx_acc(reshape(1:24,[2,3,4]),fx_fmt(16,0),'dim',2),sum(reshape(1:24,[2,3,4]),2)));
fx_log_reset();
fx_quant([0,3],f,'stream');
fx_quant([3,0],f,'stream');
r = fx_report();
assert(r.Count == 2 && r.TotalSamples == 4 && r.FirstOccurrence == 2);
fx_log_reset();
assert(height(fx_report()) == 0);
expect_error(@() fx_quant(2^53,f,'guardquant'),'fx:Exactness','guardquant');
expect_error(@() fx_mul(2^30,2^30,f,'guardmul'),'fx:Exactness','guardmul');
assert(fx_add(2^52,1,fx_fmt(53,0),'guardaddok') == 2^52-1);
expect_error(@() fx_add(2^52,2^52,f,'guardadd'),'fx:Exactness','guardadd');
expect_error(@() fx_cmul(2^30+2^30i,2^30+2^30i,f,'cancel'),'fx:Exactness','cancel');
assert(fx_quant(2^52+1,fx_fmt(53,0)) == 2^52-1);
assert(fx_quant(2^52-1,fx_fmt(53,0)) == 2^52-1);
assert(fx_quant(-1,fx_fmt(53,0,'signed',false,'overflow','wrap')) == 2^53-1);
expect_error(@() fx_fmt(54,0),'','');
expect_error(@() fx_fmt(8,-1),'','');
expect_error(@() fx_fmt(8,0,'signed',1),'','');
expect_error(@() fx_quant(NaN,f,'bad'),'fx:Input','bad');
expect_error(@() fx_mul(pow2(-1074),0.75,f,'underflow'),'fx:Exactness','underflow');
% Random reference uses integer numerators on a 2^-8 grid, never double rounding.
oldrng = rng;
cleanup = onCleanup(@() rng(oldrng));
rng(90210,'twister');
N = 100000;
num = int64(randi([-131072,131072],N,1));
bnum = int64(randi([-128,128],N,1));
rounds = {'floor','round','convergent'};
overflows = {'sat','wrap'};
checked = 0;
for signed = [false,true]
    for ir = 1:numel(rounds)
        for io = 1:numel(overflows)
            fmt = fx_fmt(8,3,'signed',signed,'round',rounds{ir},'overflow',overflows{io});
            fx_log_reset();
            [ref,over] = reference(num,8,fmt);
            actual = fx_quant(double(num)/256,fmt,'random');
            assert(isequal(actual,ref));
            report = fx_report();
            assert(report.Count == nnz(over) && report.TotalSamples == N);
            assert(report.FirstOccurrence == find(over,1));
            assert(isequal(fx_add(double(num)/256,double(bnum)/256,fmt),reference(num+bnum,8,fmt)));
            assert(isequal(fx_sub(double(num)/256,double(bnum)/256,fmt),reference(num-bnum,8,fmt)));
            assert(isequal(fx_mul(double(num)/256,double(bnum)/256,fmt),reference(num.*bnum,16,fmt)));
            checked = checked + 4*N;
        end
    end
end
% Reference register applies integer rescaling after every addition.
x = int64(randi([-100,100],31,100));
for io = 1:2
    fmt = fx_fmt(7,3,'overflow',overflows{io});
    state = zeros(1,100,'int64');
    for j = 1:size(x,1)
        state = int64(reference(state*int64(32)+x(j,:),8,fmt)*8);
    end
    assert(isequal(fx_acc(double(x)/256,fmt,'register',1),double(state)/8));
end
v = double(randi([-10,10],100,16))/64;
wide = fx_fmt(24,6);
fx_log_reset();
s = fx_acc(v,wide,'same',1,'sequential');
rseq = fx_report();
fx_log_reset();
fast = fx_acc(v,wide,'same',1,'fast');
assert(isequal(s,fast) && isequaln(rseq,fx_report()));
assert(isequal(fx_acc(complex(v,v),wide,'cx',1,'fast'),complex(s,s)));
fx_log_reset();
fprintf('verify_fx_lib PASS: hand cases, complex, unsigned, register overflow, exactness guards, fast equivalence; %d randomized int64-reference cases.\n',checked);
end

function [y,over] = reference(num, frac, fmt)
% Independent signed integer division/remainder implementation.
d = bitshift(int64(1),frac-fmt.F);
q = idivide(num,d,'floor');
r = num-q.*d;
if strcmp(fmt.round,'round')
    q = q+int64(2*r >= d);
elseif strcmp(fmt.round,'convergent')
    q = q+int64(2*r > d | (2*r == d & bitand(q,int64(1)) ~= 0));
end
limit = bitshift(int64(1),fmt.W-double(fmt.signed));
lo = -int64(fmt.signed)*limit;
hi = limit-1;
over = q < lo | q > hi;
if strcmp(fmt.overflow,'sat')
    q(q < lo) = lo;
    q(q > hi) = hi;
else
    mask = bitshift(int64(1),fmt.W)-1;
    q = bitand(q,mask);
    if fmt.signed
        q(q > hi) = q(q > hi)-bitshift(int64(1),fmt.W);
    end
end
y = double(q)/2^fmt.F;
end

function expect_error(fun, id, node)
try
    fun();
catch err
    if ~isempty(id)
        assert(strcmp(err.identifier,id) && contains(err.message,node));
    end
    return;
end
error('fx:TestFailure', 'Expected an error.');
end
