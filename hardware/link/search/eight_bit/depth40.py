"""One independent follow-up for the frozen area front end at traceback depth 40."""
from accept import *
import prototype as hw
import resource


NEW=FOLDER/'area40.json'
LOCK40=OUT/'freeze40.json'
E7=OUT/'e7'
CLAMP=E7/'clamp20.json'
LABEL='area40'
ENDPOINTS={'area40':[.24,.35,.34],'area':[.30,.38,.37],'final_rx':[.320,.318,.320]}
COUNTS40=dict.fromkeys(m.SCENARIOS,120)


def scan_bank(bank):
    script=r"""
import json, os, pathlib, re, socket, sys
bank=int(sys.argv[1])
hits=[]
folders=files=0
rx=re.compile(rb'("bank"\s*:\s*'+str(bank).encode()+rb'\b|/(samples|soft)/[^/"]+/'+
              str(bank).encode()+rb'/|--bank[ =]+'+str(bank).encode()+rb'\b)')
for start in ['results/link-search','results/link-8bit']:
    for root,dirs,names in os.walk(start):
        here=pathlib.Path(root)
        if here.parent.name in ('samples','soft'):
            folders+=1
            if str(bank) in dirs: hits.append(str(here/str(bank)))
            dirs.clear()
            continue
        dirs[:]=[d for d in dirs if d not in ('hardware','model','diagnostic-fixed','fast')]
        for name in names:
            if name.endswith(('.json','.log')) or name=='dirs':
                p=here/name
                files+=1
                if rx.search(p.read_bytes()): hits.append(str(p))
print(json.dumps(dict(host=socket.gethostname(),cache_roots=folders,metadata_files=files,hits=hits)))
"""
    local=subprocess.run([sys.executable,'-c',script,str(bank)],cwd=m.ROOT,check=True,
                         text=True,capture_output=True)
    remote=ssh(f'python3 -c {shlex.quote(script)} {bank}',capture_output=True)
    rows=[json.loads(r.stdout) for r in (local,remote)]
    assert all(r['cache_roots'] and r['metadata_files'] for r in rows)
    return rows


def tables():
    return {LABEL:NEW,'area':FOLDER/'area.json','final_rx':m.BASE,'wide_f1':m.WIDE}


def freeze40():
    assert not LOCK40.exists()
    old=validate()['area']
    assert read('freeze')['entries']['area']['centers']==ENDPOINTS['area']
    assert list(read('baseline-historic')['centers'].values())==ENDPOINTS['final_rx']
    bank=80
    scans={}
    while True:
        rows=scan_bank(bank)
        scans[bank]=rows
        if not any(row['hits'] for row in rows):
            break
        bank+=1
    cfg=json.loads(old.read_text())
    assert cfg['vit']['depth']==37
    cfg['vit']['depth']=40
    limits(cfg)
    assert not trace(cfg)['B_over']
    if NEW.exists():
        assert json.loads(NEW.read_text())==cfg
    else:
        m.write_json(NEW,cfg)
    entries={name:dict(path=rel(path),sha256=digest(path),key=key(path),
                       centers=ENDPOINTS.get(name,[0.,0.,0.])) for name,path in tables().items()}
    for entry in entries.values():
        entry['offsets']={s:v.offsets(c,.18) for s,c in zip(m.SCENARIOS,entry['centers'])}
    frozen=dict(time=time.strftime('%Y-%m-%dT%H:%M:%S%z'),original_freeze_sha256=digest(LOCK),
        bank=bank,scan=scans,counts=COUNTS40,ids=list(range(120)),rate=9600,span=.18,
        candidate=LABEL,entries=entries,bootstrap=10000,bootstrap_seed=20261123,ci=[.025,.975],
        scenarios=m.SCENARIOS,paired_seed_base=20000000+2000000*bank,
        scenario_stride=300000,shard_stride=200,edges=m.EDGES+[11,14,17,20],calls=m.COUNTS+[1,1,1,1],
        criteria=dict(target_ber=.001,bracket_both=True,upper_db_exclusive=.4,
                      max_half_width_db=.04,tail_start_zero_based=16,tail_errors=0,
                      tail_min_active=10,early_stop=False),
        low_rate=dict(rates=[4800,2400],counts={101:3,105:8},power_step_bank=101,
                      rule='verify_robustness.py',rule_sha256=digest(Path(robust.__file__))),
        comparisons=['awgn_9600_2_2','qs_7.5_4'],parity_cases=4)
    with LOCK40.open('x') as f:
        json.dump(frozen,f,indent=2)
        f.write('\n')
    print('Frozen',bank,entries[LABEL],scans,flush=True)


def verify40():
    lock=read('freeze40')
    assert lock['original_freeze_sha256']==digest(LOCK)
    assert lock['counts']==COUNTS40 and lock['ids']==list(range(120))
    assert lock['low_rate']['rule_sha256']==digest(Path(robust.__file__))
    assert lock['span']==.18 and lock['bootstrap']==10000
    assert lock['criteria']['upper_db_exclusive']==v.UPPER_LIMIT and lock['criteria']['max_half_width_db']==v.HALF_WIDTH
    for name,path in tables().items():
        info=lock['entries'][name]
        assert info['sha256']==digest(path) and info['key']==key(path)
        assert info['centers']==ENDPOINTS.get(name,[0.,0.,0.])
    before=json.loads(tables()['area'].read_text())
    before['vit']['depth']=40
    assert before==json.loads(NEW.read_text())
    return lock


def main_rate():
    lock=verify40()
    bank=lock['bank']
    use_server('e7-main')
    schedule=[j for name,path in tables().items() for s in m.SCENARIOS
              for x in lock['entries'][name]['offsets'][s]
              for j in m.items(path,s,x,bank,0,120)]
    assert len({j['output'] for j in schedule})==2880
    random.Random(812).shuffle(schedule)
    m.write_json(E7/'schedule.json',schedule)
    print('Main start',time.ctime(),len(schedule),flush=True)
    m.evaluate(schedule,8,1)
    assert all(Path(j['output']).exists() for j in schedule)
    summary={}
    for name,centers in ENDPOINTS.items():
        path=tables()[name]
        details={s:v.check(path,s,bank,120,c,lock['span'],lock['bootstrap'])
                 for s,c in zip(m.SCENARIOS,centers)}
        assert all(r['shards']==120 for r in details.values())
        tail=tails(path,centers,bank,120)
        assert all(row['calls']==600 and row['bits']==1104000 for z in tail.values() for row in z.values())
        clear=all(row['tail_errors']==0 and row['min_active']==10 for z in tail.values() for row in z.values())
        ok=clear and all(r['status']=='pass' for r in details.values())
        summary[name]=dict(bank=bank,key=key(path),centers=centers,scenarios=details,tail=tail,passed=ok)
        print(name,ok,details,flush=True)
    m.write_json(E7/'main.json',summary)


def low_rate():
    verify40()
    stress('e7/robust101',{LABEL:NEW},101,3)
    use_server('e7-robust105')
    # Reuse the single step sweep while applying the original low-rate gates.
    robust.power_step=lambda *args:read('e7/robust101/area40')
    result=robust.verify(NEW,8,8,105,E7/'robust105')
    result.pop('power_step')
    result['passed']=all(s['passed'] for rates in result['low_rate'].values() for s in rates.values())
    m.write_json(E7/'robust105/summary.json',dict(bank=105,count=8,results={LABEL:result}))
    print('low105',result['passed'],flush=True)


def consistency():
    verify40()
    reference('e7/parity',{LABEL:NEW})
    parity(NEW,'e7/local',2)
    assert (E7/'local-parity.log').read_text().count('PASS ')==4


def hardware():
    lock=verify40()
    folder=hw.HW/LABEL
    hw.snapshot(folder,json.loads(NEW.read_text()))
    assert read('hardware/area40/snapshot')['rtl']==read('hardware/area/snapshot')['rtl']
    for case in lock['comparisons']:
        hw.smoke(folder,NEW,case)
    hw.check_widths(folder,NEW)
    hw.synthesize(folder,NEW)


def clamp20():
    verify40()
    cfg=configure(e2a(),**{k:1 for k in AGC})
    changed={k:f for k,f in cfg['nodes'].items() if BASE['nodes'][k]!=f}
    assert set(changed)==set(NODES) and len(changed)==20
    assert all(v[0]==8 and v==read('area-nodes')[k]['format'] for k,v in changed.items())
    assert {k:v for k,v in cfg.items() if k!='nodes'}=={k:v for k,v in BASE.items() if k!='nodes'}
    m.write_json(CLAMP,cfg)
    folder=hw.HW/'clamp20'
    hw.snapshot(folder,cfg)
    for p in (folder/'rtl').glob('*.sv*'):
        assert digest(p)==digest(hw.RTL/p.name)
    hw.synthesize(folder,CLAMP)


if __name__=='__main__':
    resource.setrlimit(resource.RLIMIT_CORE,(0,0))
    for arg in list(sys.argv[1:]):
        {'freeze':freeze40,'main':main_rate,'low':low_rate,'parity':consistency,
         'hardware':hardware,'clamp':clamp20}[arg]()
