function verify_fx_integer()
% Compare typed kernels with the unchanged physical-double dynamic path.
rng(74103);checks=0;paths=0;fx_strict(false);fx_debug('reset');
for W=[8 38 53]
 for signed=[false true]
  for rounding={'floor','round','convergent'}
   for overflow={'sat','wrap'}
    F=min(22,W-3);fi=fx_fmt(W,F,'signed',signed,'round',rounding{1},'overflow',overflow{1});
    limit=min(2^(W-double(signed))-1,2^23-1);
    q=floor(rand(9,7)*limit);r=floor(rand(9,7)*limit);
    if signed,q=q.*sign(rand(size(q))-.5);r=r.*sign(rand(size(r))-.5);end
    a=fx_value(q,fi);b=fx_value(r,fi);
    fo=fx_fmt(W,max(0,F-2),'signed',signed,'round',rounding{1},'overflow',overflow{1});
    for cx=[false true]
     if cx,a=fx_value(complex(q,r),fi);b=fx_value(complex(r,q),fi);end
     for op={'quant','add','sub','mul','cmul','abs2','shift','acc','accSequential'}
      compare(op{1},a,b,fo);checks=checks+1;
     end
    end
    % Near-limit cases exercise fallback and the exactness-error contract.
    edge=[0 1 2^(W-double(signed))-1];if signed,edge=[edge -2^(W-1)];end
    a=fx_value(edge,fi);b=fx_value(ones(size(edge)),fi);
    for op={'quant','add','sub','mul','cmul','abs2','shift','acc','accSequential'}
     compare(op{1},a,b,fo);checks=checks+1;
    end
   end
  end
 end
end
% Different binary points, implicit expansion, empty axes, and complex zeros.
for strict=[false true]
 fx_strict(strict);
 a=fx_value(complex([-3;0;7],[0;0;0]),fx_fmt(8,6));
 b=fx_value([1 -5 12],fx_fmt(12,9));
 for op={'quant','add','sub','mul','cmul','abs2','shift','acc','accSequential'}
  compare(op{1},a,b,fx_fmt(9,4));checks=checks+1;
 end
 a=fx_value(zeros(0,3),fx_fmt(8,6));
 compare('acc',a,a,fx_fmt(16,6));checks=checks+1;
 for ov={'sat','wrap'}
  a=fx_value([3;3;-3],fx_fmt(3,0));
  compare('acc',a,a,fx_fmt(3,0,'overflow',ov{1}));checks=checks+1;
 end
end
fx_strict(false);
r=fx_debug('report');disp(r);paths=height(r); %#ok<NASGU>
fprintf('verify_fx_integer PASS: %d old/new operation cases, narrow/wide signed/unsigned, all rounding/overflow modes, values/errors and complete overflow logs.\n',checks);
end
function compare(op,a,b,f)
fx_log_reset;err1='';err2='';
try,v=run(op,double(a),double(b),f);catch e,err1=e.identifier;end
r=fx_report;fx_log_reset;
try,w=run(op,a,b,f);catch e,err2=e.identifier;end
assert(strcmp(err1,err2),'Error mismatch for %s: %s / %s',op,err1,err2);
assert(isequaln(r,fx_report),'Log mismatch for %s',op);
if isempty(err1),assert(isequaln(v,double(w)),'Value mismatch for %s',op);end
end
function y=run(op,a,b,f)
switch op
 case {'quant','abs2'},y=feval(['fx_' op],a,f,op);
 case 'shift',y=fx_shift(a,-3,f,op);
 case 'acc',y=fx_acc(a,f,op,1,'fast');
 case 'accSequential',y=fx_acc(a,f,op,1,'sequential');
 otherwise,y=feval(['fx_' op],a,b,f,op);
end
end
