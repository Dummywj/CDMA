"""Freeze at most two independent selections and run the bank 60 holdout."""
from checks import *
from signals import trace


FOLDER=m.WIDTHS/'eight_bit'
LOCK=OUT/'freeze.json'


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def freeze(specs):
    assert 1<=len(specs)<=2 and not LOCK.exists()
    entries={}
    for spec in specs:
        label,source,*offsets=spec.split(',')
        assert len(offsets)==3 and label in ['loss','area'] and label not in entries
        cfg=read('tables/'+source)
        limits(cfg)
        assert not trace(cfg)['B_over']
        cfg['name']='eight_bit_'+label
        cfg['description']='Frozen receiver experiment. Apply the experiment settings in eight_config.m.'
        path=FOLDER/(label+'.json')
        if path.exists():
            assert cfg==json.loads(path.read_text())
        else:
            m.write_json(path,cfg)
        assert not (OUT/'samples'/key(path)/'60').exists()
        entries[label]=dict(source=source,path=rel(path),centers=list(map(float,offsets)),
                            key=key(path),sha256=digest(path),structure=cfg.get('experiment',{}))
    m.write_json(LOCK,dict(time=time.ctime(),entries=entries,bank=60,span=.18,
                           bootstrap=10000,counts=COUNTS,historic=historic(),
                           also_check=['prefix','full120'],robust_bank=101,robust_count=3))


def tails(path,centers,bank,count):
    result={}
    for s,c in zip(m.SCENARIOS,centers):
        if s=='awgn': continue
        result[s]={}
        for x in v.offsets(c,.18):
            jobs=m.items(path,s,x,bank,0,count)
            data=[json.loads(Path(item['output']).read_text()) for item in jobs]
            result[s][x]=dict(tail_errors=sum(sum(r['errors'][16:]) for r in data),
                              worst=max(max(r['errors'][16:]) for r in data),
                              calls=sum(len(r['errors'][16:]) for r in data),
                              bits=sum(sum(r['bits'][16:]) for r in data),
                              min_active=min(min(r['active'][16:]) for r in data))
    return result


def independent(label,entries,n,bank):
    assert bank>=50 and bank!=60
    results={}
    for source,centers in entries.items():
        path=OUT/'tables'/(source+'.json')
        use_server(label+'-'+source)
        result=v.verify(path,bank,dict.fromkeys(COUNTS,n),8,OUT/label/(source+'.json'),
                        .18,0,50,float('inf'),centers=dict(zip(m.SCENARIOS,centers)))
        result['tail']=tails(path,centers,bank,n)
        results[source]=result
        m.write_json(OUT/label/'summary.json',results)
    return results


def validate():
    lock=read('freeze')
    paths={k:m.ROOT/info['path'] for k,info in lock['entries'].items()}
    assert lock['historic']==historic()
    for label,path in paths.items():
        entry=lock['entries'][label]
        assert digest(path)==entry['sha256'] and key(path)==entry['key']
    return paths


def holdout():
    paths=validate()
    results={}
    for label,path in paths.items():
        use_server('accept-'+label)
        centers=read('freeze')['entries'][label]['centers']
        formal(path,label,centers)
        results[label]=tails(path,centers,60,120)
        m.write_json(OUT/'holdout-tail.json',results)


def wide_check():
    # Keep the original pairs intact while checking every wide reference on the server.
    target=STAGE/'wide-copy'
    jobs=[item for s in m.SCENARIOS for x in v.offsets(0.,.18)
          for item in m.items(m.WIDE,s,x,60,0,120)]
    run_remote('wide-60',jobs,8,target)
    report=[]
    for job in jobs:
        local=Path(job['output'])
        other=target/local.relative_to(m.ROOT)
        a,b=[json.loads(p.read_text()) for p in (local,other)]
        diff=[k for k in ['errors','bits','stratum','weights','active'] if a[k]!=b[k]]
        path=Path(job['soft_cache'])
        x,y=soft(path),soft(target/path.relative_to(m.ROOT))
        report.append(dict(file=str(local.relative_to(OUT)),different=diff,
                           soft_count=len(x),soft_differences=int(np.count_nonzero(x!=y))))
        time.sleep(.025)
    m.write_json(STAGE/'wide-60.json',report)
    assert not any(r['different'] or r['soft_differences'] for r in report)


def run():
    paths=validate()
    reference('accept-parity',paths)
    stress('accept-robust',paths,101,3)
    wide_check()
    holdout()


def local_area():
    path=validate()['area']
    lock=read('freeze')
    schedule=[item for s,c in zip(m.SCENARIOS,lock['entries']['area']['centers'])
              for x in v.offsets(c,lock['span']) for item in m.items(path,s,x,lock['bank'],0,120)]
    assert len(schedule)==720
    random.Random(812).shuffle(schedule)
    m.write_json(OUT/'accept-area-local.json',schedule)
    m.evaluate(schedule,7,1)


if __name__=='__main__':
    if sys.argv[1]=='freeze':
        freeze(sys.argv[2:])
    elif sys.argv[1]=='run':
        run()
    elif sys.argv[1]=='holdout':
        holdout()
    elif sys.argv[1]=='local-area':
        local_area()
    elif sys.argv[1]=='stress':
        stress('accept-robust',validate(),101,3)
    elif sys.argv[1]=='check':
        reference('accept-parity',validate())
    elif sys.argv[1]=='local-check':
        for label,path in validate().items():
            parity(path,'local-'+label,2)
            assert (OUT/f'local-{label}-parity.log').read_text().count('PASS ')==4
