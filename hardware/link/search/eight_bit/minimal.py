"""Assess a change to the AGC detector alone while retaining a full-frame search."""
from steps import *


def candidates():
    rows={}
    for mode in (3,4):
        for p in [.29,.32,.35,.38,.42]:
            for mf in [6,7]:
                base=read('tables/extra0.11_4_1_7_8_v5_11_192')
                y={**agc(mode,p),'agc.sq':[6,1+int(mode==4)],'adc.out':[8,6],'mf.input':[8,6],'mf.product':mf}
                rows[f'only_{mode}_{p}_{mf}']=configure(base,**y)
    for p in [1.1,1.3]:
        base=read('tables/compact_2_1.25_v4_8_40')
        del base['experiment']
        for w in [1,5]:
            y={**agc(3,p),'agc.sq':[6,1],**search(1024,0,8,7),
               'search.input':[w,0],'search.cohScaled':[8,7]}
            rows[f'only_{p}_normal_{w}']=configure(base,**y)
    return rows


def run_minimal():
    use_server('agc-activity')
    single={f'agc{mode}':configure(**{**agc(mode,1.09),'agc.sq':[6,1+int(mode==4)]}) for mode in [3,4]}
    screen('agc-activity',single,5,54)
    rows=candidates()
    power('only-steps',{k:v for k,v in rows.items() if k.endswith('_6') or k.endswith('_1')})
    use_server('only')
    group={}
    for k,cfg in rows.items():
        sh=9 if 'normal' in k else 11
        for q,s,d in [(4,sh-1,40),(5,sh,36),(5,sh,192),(5,sh-1,192)]:
            c=configure(cfg,depth=d,q=q,shift=s,branchWidth=q+1,metricWidth=7)
            limits(c)
            group[f'{k}_v{q}_{s}_{d}']=c
    screen('only',group,9,63)
    shortlist('only')


if __name__=='__main__':
    run_minimal()
