"""Cross-check the frozen bank, original bootstrap, hardware sources and area accounting."""
from depth40 import *


def mapped(name,path):
    root=hw.HW/name
    cfg=read(f'hardware/{name}/synth/manifest')
    snapshot=read(f'hardware/{name}/snapshot')
    previous=read('hardware/area/synth/manifest')
    for k in ['mapping','fanout','drive','wire_ff','allow_maj3','libraries','analysis_files_sha256','yosys']:
        assert cfg[k]==previous[k],k
    assert digest(path)==cfg['width_table_sha256'] and key(path)==snapshot['key']
    assert cfg['rtl_sha256']==snapshot['rtl']
    for file,value in snapshot['rtl'].items():
        assert digest(root/'rtl'/file)==value
        assert digest((hw.RTL if name=='clamp20' else hw.HW/'area/rtl')/file)==value
    assert 'Found and reported 0 problems.' in (root/'synth/finish.log').read_text()
    assert '-DLINK_SRAM22' in (root/'synth/synth.ys').read_text()
    stats=read(f'hardware/{name}/synth/stat')['modules']['\\rx_top']
    reference=read('hardware/area/synth/area')
    area=read(f'hardware/{name}/synth/area')
    assert area['macros']==reference['macros'] and area['sram']==reference['sram']
    assert stats['area']==area['standard'] and area['standard']+area['sram']==area['total']
    delta=area['total']-reference['total']
    return dict(**area,delta_area37=delta,percent_area37=delta/reference['total']*100,
                width_sha256=digest(path),package_sha256=digest(root/'synth/link_width_pkg.svh'))


def checks():
    lock=verify40()
    report={k:mapped(k,p) for k,p in [(LABEL,NEW),('clamp20',CLAMP)]}
    cfg=json.loads(CLAMP.read_text())
    assert cfg==configure(e2a(),**{k:1 for k in AGC})
    assert read('hardware/clamp20/snapshot')['agc']=={'agc.threshLo':127,'agc.threshHi':127}
    root=hw.HW/LABEL
    assert digest(root/'smoke/link_width_pkg.svh')==report[LABEL]['package_sha256']
    assert read('hardware/area/snapshot')['testbench']==read('hardware/area40/snapshot')['testbench']
    for log in [E7/'parity/area40.log',E7/'local-parity.log']:
        assert log.read_text().count('PASS ')==lock['parity_cases']
    smoke={k:read('hardware/area40/smoke/'+k) for k in lock['comparisons']}
    for case in smoke.values():
        assert case['status']=='PASS' and int(case['decoded_bits'])==184*int(case['frames'])
        assert int(case['decisions'])==int(case['frames']) and int(case['energy_pairs'])==49*(1+int(case['frames']))
    assert trace(json.loads(NEW.read_text()))==read('signals')['area']
    q=read('hardware/area40/quantisers')
    assert q==read('hardware/area/quantisers')
    low={}
    for bank,count in lock['low_rate']['counts'].items():
        r=read(f'e7/robust{bank}/summary')
        assert r['bank']==int(bank) and r['count']==count
        low[bank]=r['results'][LABEL]['passed']
        for rate,items in r['results'][LABEL]['low_rate'].items():
            for s,d in items.items():
                for name,path in [('candidate',NEW),('wide',m.WIDE)]:
                    assert robust.low_rate(path,int(bank),int(rate),s,count)==d[name]
    report.update(parity_runs=8,quantisers=len(q),smoke_bits=sum(int(c['decoded_bits']) for c in smoke.values()),
                  low_and_step=low,old_lock=digest(LOCK),new_lock=digest(LOCK40))
    m.write_json(E7/'checks.json',report)
    return report


def comparison(s,results,bank):
    paths=tables()
    specs=[(paths[name],x) for name in ['area',LABEL] for x in results[name]['scenarios'][s]['offsets'][1]]
    sample=m.read_pairs(specs,s,bank,120)
    assert len(sample)==120
    points,draws=m.point_and_bootstrap(sample,s,10000)
    def delta(y):
        return (v.crossing([x for _,x in specs[2:]],y[...,2:])-
                v.crossing([x for _,x in specs[:2]],y[...,:2]))
    d=delta(draws)
    d=d[np.isfinite(d)]
    assert len(d)>=9900
    value=delta(points)
    assert abs(value-(results[LABEL]['scenarios'][s]['loss_db']-results['area']['scenarios'][s]['loss_db']))<1e-10
    return dict(shards=len(sample),delta_db=float(value),ci95_db=np.quantile(d,[.025,.975]).tolist())


def audit():
    lock=verify40()
    bank=lock['bank']
    manifest=read('e7/schedule')
    results=read('e7/main')
    other=read('e7/checks')
    expected={j['output']:j for n,path in tables().items() for s in m.SCENARIOS
              for x in lock['entries'][n]['offsets'][s] for j in m.items(path,s,x,bank,0,120)}
    assert len(manifest)==len(expected)==2880 and {j['output']:j for j in manifest}==expected
    assert all(Path(j['output']).exists() for j in manifest)
    assert all(j['counts']==lock['calls'] and j['edges']==lock['edges'] for j in manifest)
    assert all(j['seed']==lock['paired_seed_base']+lock['shard_stride']*int(Path(j['output']).stem)
               +lock['scenario_stride']*list(m.SCENARIOS).index(Path(j['output']).parts[-3]) for j in manifest)
    assert m.point_and_bootstrap is not small_bootstrap
    summaries={}
    for name,record in results.items():
        path=tables()[name]
        assert key(path)==record['key'] and record['bank']==bank
        for s,c in zip(m.SCENARIOS,record['centers']):
            assert v.check(path,s,bank,120,c,.18,10000)==record['scenarios'][s]
        tail=[r for scene in record['tail'].values() for r in scene.values()]
        summaries[name]=dict(main_pass=record['passed'],tail_calls=sum(r['calls'] for r in tail),
            tail_bits=sum(r['bits'] for r in tail),tail_errors=sum(r['tail_errors'] for r in tail),
            min_active=min(r['min_active'] for r in tail),
            max_upper=max(r['ci95_db'][1] for r in record['scenarios'].values()),
            max_half_width=max(r['half_width_db'] for r in record['scenarios'].values()))
    paired={s:comparison(s,results,bank) for s in m.SCENARIOS}
    report=dict(bank=bank,schedule_jobs=len(manifest),results=summaries,delta_vs_depth37=paired,
                freeze_sha256=digest(LOCK40),main_sha256=digest(E7/'main.json'),
                passed=results[LABEL]['passed'] and all(other['low_and_step'].values()))
    m.write_json(E7/'audit.json',report)
    print(json.dumps(report,indent=2))


if __name__=='__main__':
    if '--checks' in sys.argv:
        print(json.dumps(checks(),indent=2))
    else:
        audit()
