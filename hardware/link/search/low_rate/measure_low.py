"""Paired low-rate shards on two hosts. Keep the accepted 8-bit data read-only."""
import json
import hashlib
import time
from datetime import datetime
import numpy as np
from build_low import HERE, ROOT, R, MODEL, exp, d, remote, shlex, slot, os
from depth40 import scan_bank

m=exp.m
m.OUT=R
remote.STAGE=d.STAGE=R/'remote'
remote.REL=R.relative_to(ROOT)
TABLES={'wide_f1':m.WIDE,'final_rx':m.BASE,'area40':m.WIDTHS/'eight_bit/area40.json',
        'bisect_best':m.WIDTHS/'search/qs015/bisect_best.json'}
TARGETS=['final_rx','area40']
RATES=[4800,2400]
SCENES=list(m.SCENARIOS)
read=lambda p:json.loads(p.read_text())
write=m.write_json
sha=lambda p:hashlib.sha256(p.read_bytes()).hexdigest()
stamp=lambda:datetime.now().astimezone().isoformat(timespec='seconds')


def check_bank(bank):
    path=R/f'bank-{bank}.json'
    if path.exists():
        assert read(path)['unused']
        return
    rows=scan_bank(bank)
    lr=list((R/'samples').glob(f'*/{bank}'))
    other=remote.ssh(f"ls -d results/link-low-rate/samples/*/{bank} 2>/dev/null || true",
                     capture_output=True).stdout
    unused=not (any(x['hits'] for x in rows) or lr or other)
    write(path,dict(bank=bank,unused=unused,stamp=stamp(),archives=rows,local=list(map(str,lr)),remote=other))
    assert unused,path


def option(table):
    cfg=read(TABLES[table])
    n=cfg['nodes']
    v=cfg['vit']
    assert v['scale']==1 and v['normalization']=='minimum'
    return dict(coef=n['rake.scaleCoef'],sym=n['rake.sym'],weight=n['rake.weighted'],mrc=n['rake.mrc'],
                pre=n['rake.soft'],rep=n['rake.repAcc'],post=n['rake.soft'],down=0,
                vit=[v[k] for k in ['q','shift','branchWidth','metricWidth','depth']])


def local_worker(batch,deadline=None):
    digest=hashlib.sha256(json.dumps(batch).encode()).hexdigest()[:20]
    schedule=R/'schedules'/f'{digest}.json'
    write(schedule,batch)
    cmd=f"addpath('{HERE}');lr_worker('{schedule}')"
    with schedule.with_suffix('.log').open('a') as log:
        rc=slot.run(['matlab','-singleCompThread','-batch',cmd],cwd=ROOT,stdout=log,stderr=log)
    if rc.returncode or any(not os.path.isfile(x['output']) for x in batch):
        raise RuntimeError(schedule.with_suffix('.log'))


def server_worker(path,i):
    cmd=f"addpath('{HERE.relative_to(ROOT)}');lr_worker('{path}/{i}.json')"
    return f"nice -n 10 matlab -singleCompThread -batch {shlex.quote(cmd)} >{path}/{i}.log 2>&1"


def execute(label,jobs):
    remote.STAGE.mkdir(exist_ok=True,parents=True)
    (remote.STAGE/'jobs').write_text('8\n')
    os.environ.setdefault('EIGHT_LOCAL','7')
    m.evaluate_batch=local_worker
    remote.worker=server_worker
    d.use_server(label)
    pending=[x for x in jobs if not Path(x['output']).is_file()]
    print(stamp(),label,len(pending),'jobs',flush=True)
    if pending:
        m.evaluate(pending,7)
        manifest=remote.STAGE/label/'manifest.json'
        captured=[Path(x['output']+'.mat') for x in read(manifest) if x['capture']]
        if captured: remote.sync(captured,ROOT)
    print(stamp(),label,'finished',flush=True)


from pathlib import Path


def point(table,rate,scene,db,count,options=None,capture=False):
    return dict(table=table,rate=rate,scene=scene,db=round(db,5),count=count,
                options=options or {'base':option(table)},capture=capture)


def freeze(label,bank,points,**extra):
    path=R/(label+'.json')
    if path.exists():
        x=read(path)
        assert x['points']==points and x['bank']==bank and x['extra']==extra
        return x
    check_bank(bank)
    assert not list((R/'samples').glob(f'*/{bank}'))
    data=dict(label=label,bank=bank,stamp=stamp(),points=points,
              hashes={k:sha(p) for k,p in TABLES.items()},extra=extra)
    write(path,data)
    return data


def directory(plan,p):
    return R/'samples'/plan['label']/str(plan['bank'])/p['table']/str(p['rate'])/p['scene']/f"{p['db']:.5f}"


def run(plan):
    bank=plan['bank']
    assert read(R/f'bank-{bank}.json')['unused']
    jobs=[]
    for p in plan['points']:
        table=p['table']
        assert plan['hashes'][table]==sha(TABLES[table])
        delay,base,_=m.SCENARIOS[p['scene']]
        folder=directory(plan,p)
        folder.mkdir(parents=True,exist_ok=True)
        seed=20_000_000+2_000_000*bank+300_000*SCENES.index(p['scene'])
        assert p['count']<=1499
        for i in range(p['count']):
            jobs.append(dict(output=str(folder/f'{i:05d}.json'),table=str(TABLES[table]),
                         rate=p['rate'],delay=delay,base=base,offset=round(p['db']-base,5),
                         seed=seed+200*i,frames=10 if delay else 120,counts=m.COUNTS+[1]*4,
                         edges=m.EDGES+[11,14,17,20],soft_cache='',options=list(p['options'].values()),
                         capture=p['capture']))
    assert len({x['output'] for x in jobs})==len(jobs)
    execute(plan['label'],jobs)


def pilot():
    centers={4800:[[2.50,15,15],[3.05,15.55,15.55],[3.05,15.55,15.55],[2.95,15.45,15.45]],
             2400:[[2.87,14.8,14.8],[3.55,15.55,15.55],[3.55,15.55,15.55],[3.65,15.65,15.65]]}
    return freeze('pilot',110,[point(t,r,s,centers[r][i][j]+side*(.38 if j==0 else .55),16)
              for r in RATES for i,t in enumerate(TABLES) for j,s in enumerate(SCENES) for side in [-1,1]])


if __name__=='__main__':
    import sys
    label=sys.argv[1]
    run(pilot() if label=='pilot' else read(R/(label+'.json')))
