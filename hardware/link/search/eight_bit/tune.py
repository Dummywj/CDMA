"""Screen depth, precision, AGC and reduced-area alternatives on common calls."""
from short import *


def family():
    cases={}
    for mode,p,nc,fi,en in [(0,.09,128,1,5),(2,.95,128,0,3),(1,1.,128,0,3),
                            (2,1.25,128,0,3),(2,1.45,128,0,3)]:
        low=int(mode==0)
        f=5+low
        for variant in ('standard','product','conv','seg','tight','compact','tiny','gain','sym','sharp','soft'):
            y=search(nc,fi,en,5)
            y.update({'segments':24,'mf.product':f})
            if variant=='product': y.update({'mf.product':f+1,'mf.acc':f+1})
            if variant in ('conv','seg','sharp'):
                y.update({'finger.input':[8,4+low],'finger.despread':[8,4+low],'convergent':1})
                if variant=='seg':
                    y.update({'pilotGroup':8,'rakeGroup':8,'partialF':4+low})
                if variant=='sharp':
                    y.update({'rake.acc':3+low,'rake.shift':8+low})
            if variant=='tight':
                y.update({'adc.out':[7,f],'mf.input':[7,f],'rake.soft':[5,9+2*low],
                          'rake.sym':[6,6+low]})
            if variant=='tiny':
                y.update({'pilot.sym':[2,3+low],'rake.sym':[5,5+low]})
            if variant=='gain':
                y.update({'rake.scaleCoef':[5,3],'rake.shift':8+low,'rake.sym':[7,8+low]})
            if variant=='sym':
                y.update({'pilot.sym':[4,4+low],'pilot.maAcc':4+low,'pilot.hHat':10+low})
            if variant=='soft':
                y.update({'rake.weighted':11+2*low,'rake.mrc':11+2*low,
                          'rake.soft':[6,10+2*low]})
            cases[f'{variant}_{mode}_{p}']=design(mode,p,nc,y,variant in ('compact','tiny'))
    return cases


def evaluate_family(cases,label,bank,n,depths):
    group={}
    for k,cfg in cases.items():
        limits(cfg)
        shift=cfg['vit']['shift']+5-cfg['vit']['q']
        for q in [4,5]:
            for d in depths:
                for s in (shift-1,shift) if q==4 else (shift,):
                    group[f'{k}_v{q}_{s}_{d}']=configure(cfg,depth=d,q=q,shift=s,branchWidth=q+1,metricWidth=7)
    screen(label,group,n,bank)


if __name__=='__main__':
    evaluate_family(family(),'tune',57,8,[36,40,64,192])
