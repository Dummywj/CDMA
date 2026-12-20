"""One held-out validation of the selected low-rate change."""
from parity import parity
from screen_low import change
from diagnostics import analyze
from extend_l0 import tail_case
from static_check import verify
from stats_low import *


BANK=120
DEPTH=45
GAIN=5
TABLE_ORDER=['wide_f1',*TARGETS]
GRID={
    '4800-awgn':[384,[2.65,2.86,2.91]],
    '4800-qs7':[320,[15.04,15.34,15.41]],
    '4800-qs75':[320,[15.09,15.35,15.44]],
    '2400-awgn':[800,[2.94,3.15,3.17]],
    '2400-qs7':[384,[14.73,14.97,15.06]],
    '2400-qs75':[384,[14.76,14.98,15.11]]}


def selected(t,r):
    x=option(t)
    if t=='wide_f1' or r==9600: return x
    x['gain']=GAIN
    return change(x,depth=DEPTH)


def consistency():
    verify(DEPTH,{r:GAIN for r in RATES})
    parity('repair-parity',selected,cross=True)
    analyze(read(R/'diagnostics.json'),selected,'dist-repair')
    tail_case('tail-repair',{'selected':selected('area40',2400)})


def validation_plan():
    code=[HERE/x for x in ('lr_tail.m','lr_vit.cpp','lr_worker.m','lr_paths.m','build_low.py')]
    code.extend(MODEL/x for x in ('lr_front.m','lr_fingers.m','lr_vit.cpp'))
    points=[]
    for r in RATES:
        for s in SCENES:
            n,centers=GRID[f'{r}-{s}']
            for t,c in zip(TABLE_ORDER,centers):
                for d in [-.18,.18]:
                    points.append(point(t,r,s,c+d,n,{'base':selected(t,r)}))
    return freeze('l3',BANK,points,selection='g5t45',gain_over_eight=GAIN,depth=DEPTH,
                  simulations=10000,bootstrap_seed=20261123,target=.001,upper_strict=.4,
                  min_valid=9900,bracket=True,tail_zero=True,tail_min_active=10,tail_start=16,
                  table_order=TABLE_ORDER,grid=GRID,span=.18,early_stop=False,
                  sources={str(p.relative_to(ROOT)):sha(p) for p in code})


def accept():
    cross=read(R/'repair-parity-cross.json')
    assert len(cross)==2 and all(x['local']==x['server'] for x in cross)
    plan=validation_plan()
    print('Frozen',plan['stamp'],sha(R/'l3.json'),flush=True)
    run(plan)
    results=report('l3')
    for t in TARGETS:
        print(t,'passed',all(rows[t]['under_limit'] for rows in results.values()))


if __name__=='__main__':
    import sys
    for mode in sys.argv[1:]:
        if mode=='check': consistency()
        elif mode=='accept': accept()
        else: raise ValueError(mode)
