"""Separate the peak detector from the numerical precision of the data path."""
from trials import *


def low():
    c={}
    for p in (.012,.025,.045,.075,.11):
        for detector in (0,4):
            for en,scaled in [(7,6),(8,6),(9,7)]:
                for fi in ([0,1] if detector==0 else [0]):
                    s=search(1024,fi,en,scaled)
                    s.update({'agc.detector':[6,detector],'mf.product':6})
                    c[f'low_{p}_{detector}_{en}_{fi}']=design(0,p,extra=s)
    return c


def mix():
    c={}
    for mode,p in [(0,.09),(2,.55),(2,1.0),(1,.9)]:
        for nc in [128,256,512]:
            for en,scaled in ([(3,3),(4,3),(5,4),(6,4)] if mode else [(5,4),(6,4),(7,5),(8,6)]):
                x=search(nc,0 if mode else 1,en,scaled)
                x.update({'mf.product':5+int(mode==0)})
                c[f'mix_{mode}_{p}_{nc}_{en}']=design(mode,p,nc,x)
    return c


def run(name,group,bank,n=4):
    for a in group.values(): limits(a)
    screen(name,decoders(group,shifts=(-1,0)),n,bank)


if __name__=='__main__':
    run('low',low(),55)
    run('mix',mix(),55)
