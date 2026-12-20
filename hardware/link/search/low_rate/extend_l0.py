"""Retain all L0 seeds, add a bracket for each missed 2400 AWGN crossing."""
from stats_low import *


def supplement():
    original=read(R/'l0.json')
    path=R/'l0-extra.json'
    upper={'final_rx':3.71,'bisect_best':3.96}
    if not path.exists():
        points=[point(t,2400,'awgn',x,800) for t,x in upper.items()]
        data=dict(label='l0-extra',bank=original['bank'],stamp=stamp(),points=points,
                  hashes=original['hashes'],reason='Both original endpoints exceed 1e-3. Retain original upper as lower.')
        write(path,data)
    plan=read(path)
    assert plan['bank']==111 and original['hashes']==plan['hashes']
    run(plan)
    rows=read(R/'l0-stats.json')
    folders=[]
    series={}
    for t in TABLES:
        ps=[p for p in original['points'] if p['rate']==2400 and p['scene']=='awgn' and p['table']==t]
        xy=[(p['db'],directory(original,p)) for p in ps]
        if t in upper:
            assert not rows['2400-awgn'][t]['bracket']
            extra=next(p for p in plan['points'] if p['table']==t)
            xy=[xy[1],(extra['db'],directory(plan,extra))]
        series[t]=[(x,len(folders)+i) for i,(x,_) in enumerate(xy)]
        folders.extend([p for _,p in xy])
    pairs,tails=paired(folders,range(800),'awgn')
    rows['2400-awgn']=evaluate(pairs,tails,series,'awgn','wide_f1')
    write(R/'full-l0.json',rows)
    print(json.dumps(rows['2400-awgn']),flush=True)


if __name__=='__main__':
    supplement()


def tail_case(label='tail-case',extra=None):
    from screen_low import variants
    t='area40'
    tests=variants(t,2400)
    if extra:
        tests.update(extra)
        for op in tests.values():
            op.setdefault('gain',0)
    seed=20_000_000+2_000_000*111+300_000+200*132
    job=dict(seed=seed,call=19,base=15.167,offset=-.107,edges=m.EDGES+[11,14,17,20],
             counts=m.COUNTS+[1]*4,table=str(TABLES[t]),output=str(R/f'{label}.json'),
             names=list(tests),options=list(tests.values()))
    path=R/f'{label}-input.json'
    write(path,job)
    cmd=f"addpath('{HERE}');lr_tail_case('{path}')"
    slot.run(['matlab','-singleCompThread','-batch',cmd],cwd=ROOT,check=True)
    result=read(R/f'{label}.json')
    print(dict(zip(tests,[r['errors'] for r in result['runs']])))
