"""Independent confirmation before locking tables for bank 60."""
from frontier import *


def quality_trials():
    keys=['only_4_0.29_6_v5_10_192','only_4_0.29_6_v5_11_192']
    for source in ['quality_1.5_short','quality_1.2_soft','quality_1.35_filter','quality_1.35_soft','quality_1.5_trade']:
        keys.extend(f'{source}_v5_{shift}_192_7' for shift in [8,9])
    use_server('confirm-quality')
    rows=screen('confirm-quality',{k:read('tables/'+k) for k in keys},36,66)
    shortlist('confirm-quality')


def viable(label):
    d=read(label)
    result=[]
    for name,r in d['results'].items():
        if name=='base':continue
        t=read('tables/'+name)
        worst=max(r[s]['tail_max'] for s in ['qs7','qs75'])
        u=max(r[s]['ci'][1] for s in m.SCENARIOS if r[s].get('ci') is not None)
        result.append(dict(name=name,area=model(t)['total_area'],score=r['score'],upper=u,worst=worst))
    result.sort(key=lambda a:(a['area'],a['upper']))
    m.write_json(OUT/(label+'-ranked.json'),result)
    return result


def low_gate(label,keys,bank=104,count=8):
    paths=read_tables(keys)
    return stress(label,paths,bank,count)


def after_lean():
    candidates=viable('lean')
    selected=[]
    seen=set()
    for row in candidates:
        if row['score']>.385 or row['worst']>0:
            continue
        prefix=row['name'].split('_v')[0]
        if prefix in seen:
            continue
        seen.add(prefix)
        selected.append(row['name'])
        if len(selected)>=6:
            break
    for k in ['lean_4_1.35_v4_8_40_6','lean_3_1.32_v4_8_40_6']:
        if k.split('_v')[0] not in seen:
            selected.append(k)
    print('Low-rate preflight',selected,flush=True)
    low_gate('lean-stress',selected)


def after_quality():
    candidates=viable('confirm-quality')
    rows=sorted(candidates,key=lambda a:a['score'])
    selected=[r['name'] for r in rows if r['worst']==0 and r['score']<.37][:8]
    if 'only_4_0.29_6_v5_10_192' not in selected:
        selected=selected[:7]+['only_4_0.29_6_v5_10_192']
    print('Low-rate preflight',selected,flush=True)
    low_gate('quality-stress',selected)


def check_crossings(label,bank,count,specs):
    entries={}
    for spec in specs:
        k,*centers=spec.split(',')
        assert len(centers)==3
        entries[k]=list(map(float,centers))
    independent(label,entries,count,bank)


def prefreeze():
    candidates={k:[.06,.22,.20] for k in ['quality_1.35_filter_v5_9_192_7',
                'quality_1.2_soft_v5_9_192_7','quality_1.5_short_v5_8_192_7']}
    for prefix,depths in [('4_1.25',[36,38,39,40,42,44]),('1.4_short',[36,38,39,40,42,44]),
                          ('4_1.35',[38,40,42]),('1.3_out',[38,40,42])]:
        for depth in depths:
            candidates[f'lean_{prefix}_v4_8_{depth}_6']=[.32,.36,.36]
    independent('pre-freeze',candidates,64,67)


def tiebreak():
    name='lean_4_1.25_v4_8_37_6'
    previous='lean_4_1.25_v4_8_38_6'
    save(name,configure(read('tables/'+previous),depth=37))
    independent('tiebreak',{name:[.32,.36,.36]},64,67)
    low_gate('tiebreak-low',[name,previous,'lean_4_1.25_v4_8_39_6','lean_1.3_out_v4_8_40_6'])


if __name__=='__main__':
    if sys.argv[1]=='cross':
        check_crossings(sys.argv[2],int(sys.argv[3]),int(sys.argv[4]),sys.argv[5:])
    else:
        for action in sys.argv[1:]:
            {'quality':quality_trials,'low-area':after_lean,'low-quality':after_quality,
             'prefreeze':prefreeze,'tiebreak':tiebreak}[action]()
