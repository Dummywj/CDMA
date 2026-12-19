"""Shorter sweeps reduce both coherent clipping and accumulated energy."""
from combine import *


def sweep():
    cases={}
    for mode,p,nc,fi in [(0,.045,256,0),(0,.09,128,1),(0,.09,256,0),
                         (2,.72,128,0),(2,1.,128,0),(1,.9,128,0)]:
        for segments,en in [(8,5),(12,4),(16,4),(24,4),(24,3),(32,3),(48,3),(64,2)]:
            en+=int(mode==0)
            x=search(nc,fi,en,5)
            x.update({'segments':segments,'mf.product':5+int(mode==0)})
            cases[f'short{mode}_{p}_{nc}_{segments}_{en}']=design(mode,p,nc,x)
    return cases


if __name__=='__main__':
    run('short',sweep(),56,5)
