"""Test pure width, short coherent window alone, and small survivor memory."""
from checks import *
from area import model


def detector(f,p):
    # Only the negative rail on both axes reaches 0.5 in the F=0 square.
    return {**agc(0,p),'agc.detector':[f,f],'agc.sq':[2,0]}


def long_window():
    c={}
    base=read('tables/extra0.11_4_1_7_8_v5_11_192')
    for p in [.10,.11,.117]:
        for det in [3,4,6]:
            y={'agc.detector':[min(8,det+2),det],'targetPower':p}
            c[f'long_{p}_{det}']=configure(base,**y)
    for p in [.017,.023,.031,.042]:
        for name,a,fp in [('unit',7,6),('adc',6,6),('bias',6,7),('more',6,8)]:
            y={**detector(4,p),'adc.out':[8,a],'mf.input':[8,a],'mf.product':fp}
            c[f'clip_{p}_{name}']=configure(base,**y)
    for p in [.022,.03,.042]:
        for name,f,fp in [('bias5',5,6),('bias6',5,7),('nobias',5,5)]:
            y={**detector(4,p),'adc.out':[8,6],'mf.input':[8,6],'mf.acc':f,'mf.product':fp}
            c[f'clip_{p}_{name}']=configure(base,**y)
    for en in [7,8,9]:
        for sc in [6,7,8]:
            y=search(1024,0,en,sc)
            y.update({'search.input':[1,0],'search.cohScaled':[8,sc]})
            c[f'quant_{en}_{sc}']=configure(base,**y)
    for cfg in c.values():
        assert not suffix(cfg)
        limits(cfg)
    return c


def short_window():
    c={}
    for mode,p in [(3,1.2),(3,1.3),(3,1.4),(4,1.25),(4,1.35)]:
        base=read('tables/compact_2_1.25_v4_8_40')
        base=configure(base,**{**agc(mode,p),'agc.sq':[6,1+int(mode==4)]})
        for name in ['low','conv','regular','lower','shift','tight','tiny','pilot','filter']:
            y={'mf.out':[7,4],'rake.soft':[5,9]}
            if name!='regular':
                y.update({'finger.input':[7,4],'finger.despread':[8,4],'convergent':1})
            if name=='lower':
                y.update({'rake.soft':[4,8]})
            if name=='low':
                y.update({'mf.out':[6,3],'mf.input':[5,3]})
            if name=='shift':
                y.update({'mf.acc':6,'mf.product':6,'mf.out':[7,5]})
            if name=='tight':
                y.update({'rake.sym':[5,6],'pilot.sym':[2,3]})
            if name=='tiny':
                y.update({'rake.sym':[5,5],'pilot.sym':[2,3],'mf.out':[6,3]})
            if name=='pilot':
                y.update({'pilot.sym':[2,3]})
            if name=='filter':
                y.update({'mf.input':[7,5],'adc.out':[7,5],'mf.out':[8,5],'mf.coef':[8,8]})
            cfg=configure(base,**y)
            c[f'short_{mode}_{p}_{name}']=cfg
    return c


def quality():
    group={}
    for p in [1.2,1.35,1.5]:
        base=configure(read('tables/conv_2_1.25_v5_9_192'),targetPower=p,agcMode=3)
        for name,kw in {
            'conv':{},'filter':{'mf.coef':[8,8]},
            'min':{'mf.out':[7,4],'rake.soft':[5,9],'rake.sym':[6,6]},
            'scale':{'rake.shift':8,'rake.scaleCoef':[7,6],'rake.sym':[8,8]},
            'soft':{'rake.soft':[6,10],'rake.weighted':11,'rake.mrc':11},
            'pilot':{'pilot.sym':[4,4],'pilot.maAcc':4,'pilot.hHat':10},
            'short':{'segments':16},'long':{'segments':32},'sq':{'search.sq':4},
            'segment':{'pilotGroup':8,'rakeGroup':8,'partialF':4},
            'product':{'mf.product':6,'mf.acc':6},
            'trade':{'mf.input':[7,5],'adc.out':[7,5],'mf.coef':[8,8],'mf.product':6,'mf.acc':6},
        }.items():
            group[f'quality_{p}_{name}']=configure(base,**kw)
    return group


def sweep_decoder(label,group,bank,n,options):
    use_server(label)
    cases={}
    for name,cfg in group.items():
        for q,shift,d,mw in options:
            k=f'{name}_v{q}_{shift}_{d}_{mw}'
            cases[k]=configure(cfg,depth=d,q=q,shift=shift,branchWidth=q+1,metricWidth=mw)
            limits(cases[k])
    return screen(label,cases,n,bank)


def shortlist(label):
    rows=read(label)['results']
    best={}
    for name,r in rows.items():
        if name=='base': continue
        cfg=read('tables/'+name)
        k=name.split('_v')[0]
        area=model(cfg)['total_area']
        entry=dict(score=r['score'],area=area,name=name)
        if k not in best or entry['score']<best[k]['score']:
            best[k]=entry
    m.write_json(OUT/(label+'-best.json'),sorted(best.values(),key=lambda row:row['score']))


def first():
    long=long_window()
    sweep_decoder('refine-long',long,59,10,[(4,10,36,7),(5,11,36,7),(5,10,192,7),(5,11,192,7),(5,12,192,7)])
    shortlist('refine-long')


def second():
    group=short_window()
    sweep_decoder('refine-small',group,61,10,[(4,8,36,6),(4,8,40,6),(4,8,40,7),(5,9,40,7),(4,8,48,7)])
    shortlist('refine-small')


def third():
    sweep_decoder('refine-quality',quality(),62,12,[(5,9,36,7),(5,9,40,7),(5,9,64,7),
                  (4,8,192,7),(5,8,192,7),(5,9,192,7),(6,9,192,7)])
    shortlist('refine-quality')


if __name__=='__main__':
    for target in sys.argv[1:]:
        {'long':first,'small':second,'quality':third}[target]()
