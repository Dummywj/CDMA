"""Isolate input quantization at common, nonlimiting path precision."""
from stats_low import *


def contrasts():
    plan=read(R/'coarse.json')
    result={}
    for r in RATES:
        for s in SCENES:
            for t in TARGETS:
                points=[p for p in plan['points'] if p['rate']==r and p['scene']==s and p['table']==t]
                folders=[directory(plan,p) for p in points]
                pairs,tails=paired(folders,range(36),s)
                names=['metric','decode','decode_post']
                sel=[j*len(p['options'])+list(p['options']).index(k)
                     for k in names for j,p in enumerate(points)]
                pairs=[(x,y[:,sel],z) for x,y,z in pairs]
                idx={k:[(p['db'],2*i+j) for j,p in enumerate(points)] for i,k in enumerate(names)}
                data=evaluate(pairs,[tails[j] for j in sel],idx,s,'metric')
                assert all(z['eligible'] for z in data.values())
                result[f'{r}-{s}-{t}']=data
    write(R/'controlled.json',result)


if __name__=='__main__':
    contrasts()
