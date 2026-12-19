"""Generate controls, individual remedies and coordinated binary points."""
from variant import *


def read(name):
    return json.loads((OUT/(name+'.json')).read_text())


def e2a():
    c=deepcopy(BASE)
    for k,name in read('selected').items():
        if k not in AGC:
            c['nodes'][k]=read('tables/'+name)['nodes'][k]
    return c


def search(nc=1024,fi=0,energy=6,scaled=5):
    f={'search.'+k:energy for k in ['sq','instEnergy','avgEnergy','iirDiff','iirStep','floorSum']}
    f.update({'search.input':[5,fi],'search.despread':[6,fi],'search.cohAcc':fi,
              'search.cohScaled':[6,scaled]})
    if nc!=1024:
        f['nc']=nc
    return f


def agc(mode,power):
    a={k:0 for k in AGC}
    a.update({'targetPower':power,'agc.detector':[6,4],'agc.sq':[7,1 if mode==2 else 0]})
    if mode:
        a['agcMode']=mode
    return a


def design(mode=0,power=.105,nc=1024,extra=None,compact=False):
    small=mode==0
    f=int(small)
    fp=6+f
    shift=9+2*f
    c={'adc.out':[8,6+f],'mf.input':[8,6+f],'mf.coef':[8,7],
       'mf.product':fp,'mf.acc':5+f,'mf.out':5+f,
       'finger.input':[6,2+f],'finger.despread':[7,2+f],
       'pilot.acc':2+f,'rake.acc':2+f,'pilot.shift':7+f,'rake.shift':7+f,
       'pilot.scaleCoef':8,'pilot.sym':[3,3+f],'pilot.maAcc':3+f,'pilot.hHat':9+f,
       'rake.scaleCoef':[2,0],'rake.sym':[7,7+f],'rake.weighted':10+2*f,
       'rake.mrc':10+2*f,'rake.repAcc':10+2*f,'rake.soft':[8,10+2*f],
       'q':5,'metricWidth':7,'branchWidth':6,'shift':shift}
    if compact:
        c.update({'rake.soft':[5,shift],'rake.sym':[6,6+f],'q':4,'branchWidth':5,
                  'shift':shift-1,'metricWidth':6,'adc.out':[6,4+f],'mf.input':[6,4+f]})
    c.update(search(nc,0,6 if nc==1024 else 4,5 if nc==1024 else 3))
    if power is not None:
        c.update(agc(mode,power))
    if extra: c.update(extra)
    cfg=configure(**c)
    if power is not None: limits(cfg)
    return cfg


def decoders(group,depths=(36,),shifts=(-1,0,1)):
    ans={}
    for name,c in group.items():
        for d in depths:
            for q in (4,5,6):
                for diff in shifts:
                    shift=c['vit']['shift']+(q-c['vit']['q'])+diff
                    ans[f'{name}_v{q}_{shift}_{d}']=configure(c,depth=d,q=q,shift=shift,branchWidth=q+1,metricWidth=7)
    return ans


def e2():
    a=e2a()
    out={'e2a':a, 'e2a_strict':configure(a,**{k:0 for k in AGC})}
    b={}
    for p in [.05,.08,.11,None]:
        for en,scaled in [(5,3),(6,4),(6,5),(7,6),(8,5)]:
            name=f'b{p}_{en}_{scaled}'
            b[name]=design(power=p,extra=search(1024,0,en,scaled))
    for f in [0,1,2,3,5]:
        for p in [.08,.11]:
            b[f'det{f}_{p}']=design(power=p,extra={'agc.detector':[8,f]})
    out.update(decoders(b))
    return out


def individual():
    out={}
    for mode in [1,2]:
        out[f'agc{mode}']=configure(**agc(mode,1.09))
    for k in ['pilot','rake']:
        for n in [0,8,16]:
            for f in [2,3]:
                opts={k+'.acc':f,k+'Group':n,'partialF':4,'convergent':1}
                out[f'{k}{n}_{f}']=configure(**opts)
                if n:
                    opts['convergent']=0
                    out[f'{k}{n}_{f}up']=configure(**opts)
    for nc in [128,256,512]:
        for fi in [0,1]:
            for en in [3,4,5,6]:
                out[f'search{nc}_{fi}_{en}']=configure(**search(nc,fi,en,3 if en<=4 else 4))
    for f in [5,6]:
        out[f'reverse{f}']=configure(**{'mf.acc':f,'reverse':1})
        out[f'normal{f}']=configure(**{'mf.acc':f})
    return out


if __name__=='__main__':
    if sys.argv[1]=='control':
        parity(m.BASE,'off')
        parity(save('mixed',design(2,1.09,128,{'pilotGroup':8,'rakeGroup':8,'convergent':1,'reverse':1})), 'mixed',1)
    if sys.argv[1]=='e2':
        screen('e2',e2(),5,53)
    if sys.argv[1]=='individual':
        screen('individual',individual(),5,54)
