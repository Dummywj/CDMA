"""Paired log-BER interpolation, matching the E7 bootstrap and tail checks."""
from measure_low import *
from collections import defaultdict
from verify_ber import crossing


def interval(value,draws):
    valid=draws[np.isfinite(draws)]
    if not len(valid) or not np.isfinite(value):
        return dict(value=None,ci=None,half=None,valid=len(valid))
    lo,hi=np.quantile(valid,[.025,.975])
    return dict(value=float(value),ci=[float(lo),float(hi)],half=float(max(value-lo,hi-value)),valid=len(valid))


def paired(folders,indices,scenario):
    pairs=[]
    tails=[]
    for i in indices:
        rows=[read(folder/f'{i:05d}.json') for folder in folders]
        ref=rows[0]
        assert all(all(x[k]==ref[k] for k in ['bits','stratum','weights']) for x in rows)
        b=np.asarray(ref['bits'])
        errors=np.column_stack([np.asarray(x['errors']).reshape(len(b),-1) for x in rows])
        idx=np.array(ref['stratum'])
        weights=np.atleast_1d(ref['weights'])
        pairs.append((idx,errors/b[:,None],weights))
        if scenario!='awgn':
            assert len(idx)==21 and (idx[16:]==np.arange(8,13)).all()
            active=np.column_stack([np.repeat(np.asarray(x['active'])[:,None],
                       np.asarray(x['errors']).size//len(b),axis=1) for x in rows])
            tails.append((errors[16:].sum(0),active[16:].min(0),b[16:].sum()))
    if not tails: return pairs,[None]*errors.shape[1]
    er,act,bits=zip(*tails)
    return pairs,[dict(errors=int(a),min_active=int(b),bits=int(sum(bits)),calls=5*len(pairs))
                  for a,b in zip(np.sum(er,0),np.min(act,0))]


def evaluate(pairs,tails,series,scene,reference,simulations=10000):
    values,draws=exp.small_bootstrap(pairs,scene,simulations)
    result={}
    samples={}
    for key,col in series.items():
        x,idx=zip(*sorted(col))
        x=list(x)
        assert len(idx)==2,(key,x)
        point=values[list(idx)]
        boot=draws[:,list(idx)]
        bracket=bool(point[0]>.001>=point[1])
        tail=[tails[i] for i in idx]
        good=all(a is None or (a['errors']==0 and a['min_active']==10) for a in tail)
        samples[key]=(crossing(x,point),crossing(x,boot))
        result[key]=dict(n=len(pairs),db=x,ber=point.tolist(),tail=tail,tail_ok=good,bracket=bracket,
                         crossing=interval(*samples[key]))
    x0,y0=samples[reference]
    for key,row in result.items():
        x,y=samples[key]
        loss=interval(x-x0,y-y0)
        row['reference']=reference
        row['loss']=loss
        row['eligible']=bool(row['bracket'] and result[reference]['bracket'] and
                             row['tail_ok'] and result[reference]['tail_ok'] and
                             loss['valid']>=simulations*.99)
        row['under_limit']=bool(row['eligible'] and loss['ci'][1]<.4)
    return result


def group(plan,points,reference=None,partial=False):
    scene=points[0]['scene']
    folders=[directory(plan,p) for p in points]
    series=defaultdict(list)
    i=0
    for p in points:
        assert p['scene']==scene and p['rate']==points[0]['rate']
        for opt in p['options']:
            key=p['table'] if opt=='base' else p['table']+'/'+opt
            series[key].append((p['db'],i))
            i+=1
    assert len({p['count'] for p in points})==1
    ids=list(range(points[0]['count']))
    if partial:
        ids=[i for i in ids if all((d/f'{i:05d}.json').exists() for d in folders)]
        if len(ids)<2: return {}
    pairs,tails=paired(folders,ids,scene)
    return evaluate(pairs,tails,series,scene,reference or points[0]['table'])


def report(label,partial=False):
    plan=read(R/(label+'.json'))
    result={}
    for r in RATES:
        for scene in SCENES:
            points=[p for p in plan['points'] if p['scene']==scene and p['rate']==r]
            if not points: continue
            rows=group(plan,points,partial=partial)
            result[f'{r}-{scene}']=rows
            for key,z in rows.items():
                print(r,scene,key,z['n'],np.round(z['ber'],6),round(z['crossing']['value'] or 0,4),
                      'bracket' if z['bracket'] else 'OUT',
                      round(z['loss']['value'] or 0,4),np.round(z['loss']['ci'] or [],4),z['tail_ok'],flush=True)
    if not partial: write(R/(label+'-stats.json'),result)
    return result


def old():
    root=ROOT/'results/link-8bit'
    folder=root/'samples'/m.table_key(m.WIDE)
    main=read(root/'e7/main.json')
    rows={}
    for scene in SCENES:
        ref=main['area40']['scenarios'][scene]
        off=ref['offsets'][0]
        folders=[folder/'80/9600'/scene/f'{a:+.4f}' for a in off]
        pairs,tail=paired(folders,range(120),scene)
        x=[[a+m.SCENARIOS[scene][1],k] for k,a in enumerate(off)]
        data=evaluate(pairs,tail,{'wide_f1':x},scene,'wide_f1')['wide_f1']
        assert abs(ref['crossings_db'][0]-data['crossing']['value'])<1e-10
        rows[scene]=dict(wide_f1=data,**{t:main[t]['scenarios'][scene] for t in TARGETS})
    files=sorted(folder.glob('*/9600/awgn/+0.0000/*.json'))
    rows['nominal']=direct([files],'awgn',['wide_f1'])
    rows['source']=str(folder.relative_to(ROOT))
    rows['nominal_files']=[str(p.relative_to(folder)) for p in files]
    write(R/'archive9600.json',rows)


def direct(groups,scene,names):
    pairs=[]
    for files in zip(*groups,strict=True):
        data=[read(p) for p in files]
        row=data[0]
        assert all(x['bits']==row['bits'] and x['stratum']==row['stratum'] for x in data)
        matrix=np.column_stack([x['errors'] for x in data])/np.array(row['bits'])[:,None]
        pairs.append((np.array(row['stratum']),matrix,np.atleast_1d(row['weights'])))
    y,b=exp.small_bootstrap(pairs,scene,10000)
    return {name:dict(n=len(pairs),ber=interval(y[i],b[:,i]),
                      delta=interval(y[i]-y[0],b[:,i]-b[:,0])) for i,name in enumerate(names)}


def nominal():
    plan=read(R/'nominal.json')
    data={}
    for r in RATES:
        pts=[p for p in plan['points'] if p['rate']==r]
        files=[[directory(plan,p)/f'{i:05d}.json' for i in range(p['count'])] for p in pts]
        data[r]=direct(files,'awgn',[p['table'] for p in pts])
    write(R/'nominal-stats.json',data)


if __name__=='__main__':
    import sys
    for label in sys.argv[1:]:
        if label=='archive9600': old()
        elif label=='nominal': nominal()
        else: report(label)
