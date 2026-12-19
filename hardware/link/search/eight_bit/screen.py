"""Extended-tail one-point paired screens and independent follow-up."""
from experiment import *
from copy import deepcopy
import numpy as np

BASE=json.loads(m.BASE.read_text())
NODES=[k for k,(w,f) in BASE['nodes'].items() if w>8]
AGC=NODES[:3]


def configure(parent=BASE, **changes):
    result=deepcopy(parent)
    for k,val in changes.items():
        if k in result['nodes']:
            result['nodes'][k]=val if isinstance(val,list) else [8,val]
        elif k in result['vit']:
            result['vit'][k]=val
        elif k in result['agc']:
            result['agc'][k]=val
        else:
            result.setdefault('experiment',{})[k]=val
    return result


def save(name,cfg):
    path=OUT/'tables'/(name+'.json')
    if path.exists():
        assert cfg==json.loads(path.read_text()),name
    else:
        m.write_json(path,cfg)
    return path


def single():
    return {f'{k}_{fp}':configure(**{key:fp for key in (AGC if k in AGC else [k])})
            for k in NODES if k not in AGC[1:]
            for w,f in [BASE['nodes'][k]] for fp in range(f,max(-1,f-(w-8)-1),-1)}


def screen(label,configs,n,bank=51,offset=.32):
    assert bank>=50 and bank!=60
    paths={name:save(name,cfg) for name,cfg in configs.items()}
    paths['base']=m.BASE
    schedule=[item for s in m.SCENARIOS for path in [m.WIDE,*paths.values()]
              for item in m.items(path,s,0 if path==m.WIDE else offset,bank,0,n)]
    random.Random(812).shuffle(schedule)
    print(label,len(schedule),time.ctime(),flush=True)
    m.evaluate(schedule,JOBS,2,DEADLINE)
    result={}
    for name,path in paths.items():
        result[name]={'key':m.table_key(path)}
        for s in m.SCENARIOS:
            row=m.stats(path,s,offset,bank,n,parent=m.BASE)
            assert row['shards']==n
            files=m.items(path,s,offset,bank,0,n)
            if s!='awgn':
                rows=[json.loads(Path(i['output']).read_text()) for i in files]
                row['tail_max']=int(max(max(d['errors'][16:]) for d in rows))
                row['tail_min_active']=int(min(min(d['active'][16:]) for d in rows))
            result[name][s]=row
        scores=[result[name][s].get('loss',100) for s in m.SCENARIOS]
        result[name]['score']=max(scores) if None not in scores else 100
        print(name,*[round(x,4) if x is not None else '-' for x in scores],flush=True)
    m.write_json(OUT/(label+'.json'),dict(bank=bank,offset=offset,n=n,results=result))
    return result


def best(rows):
    return {k:min((name for name in rows if name.startswith(k+'_')),
                  key=lambda name:rows[name]['score']) for k in NODES if k not in AGC[1:]}


if __name__=='__main__':
    cfgs=single()
    rows=screen('e1',cfgs,4)
    picks=best(rows)
    m.write_json(OUT/'e1-picks.json',picks)
    if len(sys.argv)>1:
        screen('e1-paired',{k:cfgs[k] for k in picks.values() if rows[k]['score']<1.3},36,52)
