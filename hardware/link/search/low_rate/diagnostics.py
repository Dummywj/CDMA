"""Weighted empirical distributions at each target's original crossing."""
from measure_low import *


def coordinates(t,r,s):
    if r==9600:
        return read(R/'archive9600.json')[s][t]['crossings_db'][1]
    return read(R/'l0-stats.json')[f'{r}-{s}'][t]['crossing']['value']


def diag_plan():
    return freeze('diagnostics',113,[point(t,r,s,coordinates(t,r,s),4,capture=True)
                  for r in [9600,*RATES] for t in TARGETS for s in SCENES])


def stats(path,files,rate,scene):
    counts=read(path)
    hist=np.atleast_2d(counts['rows'])
    data=read(files[0])
    weights=np.atleast_1d(data['weights'])
    if scene=='awgn':
        per=np.ones(len(files))
    else:
        strata=np.array(data['stratum'])
        per=np.tile([weights[k-1]/sum(strata==k) for k in strata],len(files))
    per=per/per.sum()
    y=per@hist
    result=dict(n=len(files),coef=counts['coef'],frames=int(hist[:,-1].sum()),calls=len(per))
    for i,(key,start,end,lo) in enumerate([('pre',4,36,-16),('rep',36,165,-64),
                                            ('post',165,197,-16),('code',197,213,0)]):
        h=y[start:end]
        p=h/h.sum()
        values=np.arange(len(p))+lo
        assert np.allclose(hist[:,start:end].sum(1),h.sum())
        clips=y[i]/h.sum()
        if rate==9600 and i in (1,2): clips=None
        result[key]=dict(raw_count=int(hist[:,start:end].sum()),min_value=lo,pmf=p.tolist(),
                         rms_lsb=float(np.sqrt(p@(values**2))),mean_lsb=float(p@values),
                         p05_50_95=values[np.searchsorted(p.cumsum(),[.05,.5,.95])].tolist(),
                         rails=float(p[0]+p[-1]),clip=clips)
    return result


def analyze(plan,settings=None,label='dist'):
    folder=R/label
    rows=[]
    for p in plan['points']:
        t,r,s=p['table'],p['rate'],p['scene']
        key=f'{r}-{s}-{t}'
        files=[str(directory(plan,p)/f'{i:05d}.json.mat') for i in range(p['count'])]
        rows.append(dict(files=files,rate=r,option=settings(t,r) if settings else option(t),
                         frames=120 if s=='awgn' else 10,output=str(folder/(key+'.json'))))
    path=folder/'jobs.json'
    write(path,rows)
    cmd=f"addpath('{HERE}');lr_diag('{path}')"
    slot.run(['matlab','-singleCompThread','-batch',cmd],cwd=ROOT,check=True)
    result={}
    for p,row in zip(plan['points'],rows):
        path=Path(row['output'])
        files=[Path(f).with_suffix('') for f in row['files']]
        result[path.stem]=dict(db=p['db'],**stats(path,files,p['rate'],p['scene']))
    write(R/(label+'-stats.json'),result)


if __name__=='__main__':
    plan=diag_plan()
    run(plan)
    analyze(plan)
