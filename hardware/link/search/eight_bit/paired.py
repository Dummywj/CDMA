"""Resolve close E1 formats, then estimate independent paired crossings."""
from trials import *


def resolve():
    old=read('e1')['results']
    group={name:cfg for name,cfg in single().items() if old[name]['score']<1.2}
    rows=screen('e1-more',group,16,51)
    def score(name):
        a=[rows[name][s]['delta'] for s in m.SCENARIOS]
        return max(a)+sum(a)/3
    picks=read('e1-picks')
    for k in picks:
        opts=[i for i in group if i.startswith(k+'_')]
        if opts:
            picks[k]=min(opts,key=score)
    m.write_json(OUT/'selected.json',picks)


def crossing_group(label, configs, n, bank, span=.24):
    assert bank>=50 and bank!=60
    paths={name:save(name,cfg) for name,(cfg,centers) in configs.items()}
    tables={'base':(m.BASE,[.32]*3), **{k:(p,configs[k][1]) for k,p in paths.items()}}
    schedule=[item for i,s in enumerate(m.SCENARIOS) for path,c in tables.values()
              for x in v.offsets(c[i],span) for item in m.items(path,s,x,bank,0,n)]
    random.Random(812).shuffle(schedule)
    print(label,len(schedule),time.ctime(),flush=True)
    m.evaluate(schedule,JOBS,2,DEADLINE)
    results={}
    for name,(path,cs) in tables.items():
        results[name]={'key':key(path)}
        for i,s in enumerate(m.SCENARIOS):
            left,right=v.offsets(.32,span),v.offsets(cs[i],span)
            pairs=m.read_pairs([(m.BASE,x) for x in left]+[(path,x) for x in right],s,bank,n)
            assert len(pairs)==n
            p,b=m.point_and_bootstrap(pairs,s,10000)
            calc=lambda y:v.crossing(right,y[...,2:])-v.crossing(left,y[...,:2])
            delta=calc(p)
            draws=calc(b)
            ok=np.isfinite(draws)
            result=dict(shards=n,offsets=[left,right],ber=p.tolist(),finite=int(ok.sum()),
                        bracket=bool(p[0]>1e-3>=p[1] and p[2]>1e-3>=p[3]),
                        delta=float(delta) if np.isfinite(delta) else None,
                        ci=np.quantile(draws[ok],[.025,.975]).tolist() if ok.mean()>=.99 else None)
            results[name][s]=result
        print(name,[(results[name][s]['bracket'],results[name][s]['delta']) for s in m.SCENARIOS],flush=True)
    m.write_json(OUT/(label+'.json'),dict(bank=bank,n=n,results=results))


def confirm():
    rows=read('e1-more')['results']
    configs={}
    for name in read('selected').values():
        if name in rows:
            offsets=[round(.32+max(0,rows[name][s]['delta']),2) for s in m.SCENARIOS]
            configs[name]=(single()[name],offsets)
    crossing_group('e1-paired',configs,56,52,.26)


if __name__=='__main__':
    (resolve if sys.argv[1]=='resolve' else confirm)()
