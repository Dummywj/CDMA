"""Lock independently sized grids before starting each formal bank."""
from stats_low import *
import math


def estimate():
    data=read(R/'pilot-stats.json')
    rows={}
    for r in RATES:
        for s in SCENES:
            key=f'{r}-{s}'
            pilot=data[key]
            counts={}
            for name,z in pilot.items():
                if name=='wide_f1': continue
                loss=z['loss']
                if loss['half'] is None: continue
                counts[name]=math.ceil(z['n']*(loss['half']/.05)**2)
            rows[key]=dict(projected_counts=counts)
    write(R/'sizing.json',rows)
    return rows


def formal(label,bank,grid,settings,tables):
    points=[]
    for r in RATES:
        for s in SCENES:
            count,span,centers=grid[f'{r}-{s}']
            assert len(centers)==len(tables)
            for t,c in zip(tables,centers):
                for db in (c-span,c+span):
                    points.append(point(t,r,s,db,count,{'base':settings(t,r)}))
    plan=freeze(label,bank,points,simulations=10000,bootstrap_seed=20261123,target=.001,
                upper_strict=.4,bracket=True,tail_zero=True,tail_min_active=10,tail_start=16,
                grid=grid,early_stop=False,half_target=.05 if label=='l0' else None)
    run(plan)
    report(label)


def fixed(t,r):
    return option(t)


def nominal_plan():
    return freeze('nominal',114,[point(t,r,'awgn',2.512,160 if r==4800 else 320)
                                  for r in RATES for t in ['wide_f1',*TARGETS]])


L0={
    '4800-awgn':[384,.205,[2.56,2.99,3.02,2.80]],
    '4800-qs7':[160,.22,[15.10,15.41,15.55,15.38]],
    '4800-qs75':[160,.22,[15.11,15.42,15.54,15.36]],
    '2400-awgn':[800,.22,[2.92,3.27,3.42,3.52]],
    '2400-qs7':[240,.22,[14.77,15.14,15.28,15.25]],
    '2400-qs75':[240,.22,[14.73,15.10,15.26,15.18]]}


if __name__=='__main__':
    import sys
    for name in sys.argv[1:]:
        if name=='estimate': print(estimate())
        if name=='l0':
            assert all((R/'baseline-parity'/f'{t}.log').read_text().count('PASS ')==12 for t in TABLES)
            formal('l0',111,L0,fixed,list(TABLES))
        if name=='nominal':
            run(nominal_plan())
            nominal()
