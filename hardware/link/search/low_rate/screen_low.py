"""One-factor substitutions and paired low-cost rate controls."""
from stats_low import *
import copy


def change(x,**args):
    y=copy.deepcopy(x)
    for k,v in args.items():
        if k in ['q','shift','branch','metric','depth']:
            y['vit'][['q','shift','branch','metric','depth'].index(k)]=v
        else:
            assert k in y,k
            y[k]=v
    return y


def variants(t,r):
    base=option(t)
    wide=option('wide_f1')
    tests={'base':base}
    for name in ['coef','sym','weight','mrc','pre','rep','post']:
        tests[name]=change(base,**{name:wide[name]})
    tests['decode']=change(base,vit=wide['vit'][:4]+base['vit'][4:])
    tests['metric']=change(base,metric=20)
    tests['depth']=change(base,depth=192)
    tests['pre_group']=change(base,**{k:wide[k] for k in ['sym','weight','mrc','pre']})
    tests['decode_post']=change(tests['decode'],post=wide['post'])
    tests['backend']=wide
    for down in [0,1,2]:
        for shift in [7,8,9]:
            if down==0 and shift==8: continue
            tests[f'd{down}s{shift}']=change(base,down=down,shift=shift)
    for shift in [6,7]:
        tests[f'raw{shift}']=change(base,post=base['rep'],shift=shift)
    for down in [0,1]:
        tests[f'pre8d{down}']=change(base,pre=[5,8],post=[5,8],down=down,shift=7)
    for down in [1,2]:
        x=change(base,down=down)
        tests[f'd{down}q5']=change(x,q=5,shift=9,branch=6,metric=7)
        tests[f'd{down}depth']=change(x,depth=192)
        tests[f'd{down}sym7']=change(x,sym=[7,7])
    if r==4800:
        assert base['coef']==[2,0]
    return tests


def plan_screen(label,bank,coordinates,count,settings):
    points=[]
    for r in RATES:
        for s in SCENES:
            for t in ['wide_f1',*TARGETS]:
                for db in coordinates(t,r,s):
                    variants={'base':option(t)} if t=='wide_f1' else settings(t,r)
                    points.append(point(t,r,s,db,count,variants))
    return freeze(label,bank,points)


def analyze_screen(label):
    plan=read(R/(label+'.json'))
    result={}
    for r in RATES:
        for scene in SCENES:
            points=[p for p in plan['points'] if p['scene']==scene and p['rate']==r]
            rows=group(plan,points,'wide_f1')
            for t in TARGETS:
                selected=[p for p in points if p['table']==t]
                diff=group(plan,selected,t)
                for k,v in diff.items():
                    rows[k].update(delta=v['loss'],paired_valid=v['eligible'])
            result[f'{r}-{scene}']=rows
            print(r,scene,len(rows),'bracketed',sum(x['bracket'] for x in rows.values()),flush=True)
    write(R/(label+'-stats.json'),result)
    return result


def coarse(t,r,s):
    data=read(R/'l0-stats.json')[f'{r}-{s}']
    lo=data['wide_f1']['crossing']['value']
    if t=='wide_f1': return lo-.23,lo+.23
    hi=data[t]['crossing']['value']
    return lo+.015,max(hi+.19,lo+.62)


if __name__=='__main__':
    p=plan_screen('coarse',112,coarse,36,variants)
    run(p)
    analyze_screen('coarse')
