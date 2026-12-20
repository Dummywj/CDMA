"""Audit the frozen grids and compare independent before/after estimates."""
from stats_low import *


def load_grid(label):
    plan=read(R/f'{label}.json')
    assert plan['hashes']=={k:sha(p) for k,p in TABLES.items()}
    if label=='l3':
        assert all(sha(ROOT/p)==h for p,h in plan['extra']['sources'].items())
    rows=read(R/('full-l0.json' if label=='l0' else 'l3-stats.json'))
    folder_map={(p['rate'],p['scene'],p['table'],p['db']):directory(plan,p) for p in plan['points']}
    if label=='l0':
        more=read(R/'l0-extra.json')
        folder_map.update({(p['rate'],p['scene'],p['table'],p['db']):directory(more,p) for p in more['points']})
    return rows,folder_map


def recompute(rows,folders,r,s):
    data=rows[f'{r}-{s}']
    tables=['wide_f1',*TARGETS]
    grid=[folders[r,s,t,x] for t in tables for x in data[t]['db']]
    n=data['wide_f1']['n']
    pairs,tail=paired(grid,range(n),s)
    y,b=m.point_and_bootstrap(pairs,s,10000)
    values=np.vstack([y,b])
    curves={}
    for i,t in enumerate(tables):
        row=data[t]
        assert row['n']==n and row['tail']==tail[2*i:2*i+2]
        assert np.allclose(y[2*i:2*i+2],row['ber'],rtol=0,atol=1e-14)
        curve=crossing(row['db'],values[:,2*i:2*i+2])
        curves[t]=curve-curves['wide_f1'] if i else curve
        if i:
            diff=curves[t]
            assert np.allclose(np.quantile(diff[1:],[.025,.975]),row['loss']['ci'],rtol=0,atol=1e-10)
    return curves


def audit():
    before=load_grid('l0')
    after=load_grid('l3')
    rng=np.random.default_rng(111120)
    out={}
    for r in RATES:
        for s in SCENES:
            ctrl=recompute(*before,r,s)
            repaired=recompute(*after,r,s)
            perm=np.r_[0,1+rng.permutation(10000)]
            key=f'{r}-{s}'
            data=after[0][key]
            out[key]={}
            for t in TARGETS:
                delta=repaired[t]-ctrl[t][perm]
                out[key][t]=dict(n=[before[0][key][t]['n'],data[t]['n']],
                                 change=interval(delta[0],delta[1:]))
    rows=after[0]
    summary={}
    for t in ['wide_f1',*TARGETS]:
        tail=[x for v in rows.values() for x in v[t]['tail'] if x]
        summary[t]=dict(brackets=sum(int(v[t]['bracket']) for v in rows.values()),
                        max_half=max(v[t]['loss']['half'] for v in rows.values()),
                        max_upper=max(v[t]['loss']['ci'][1] for v in rows.values()),
                        min_active=min(x['min_active'] for x in tail),
                        tail_errors=sum(x['errors'] for x in tail),tail_bits=sum(x['bits'] for x in tail),
                        tail_calls=sum(x['calls'] for x in tail),
                        passed=all(v[t]['under_limit'] for v in rows.values()))
    write(R/'audit.json',dict(summary=summary,delta=out,lock=sha(R/'l3.json')))
    print(summary)


if __name__=='__main__':
    audit()
