"""Check frozen identifiers, sample coverage, smoke tests and area provenance."""
from accept import *


def paired_change(path,s,summary):
    baseline=read('baseline-historic')['scenarios'][s]
    original=baseline['offsets'][1]
    updated=summary['offsets'][1]
    spec=[(p,x) for p,offsets in [(m.BASE,original),(path,updated)] for x in offsets]
    pairs=m.read_pairs(spec,s,60,120)
    assert len(pairs)==120
    sample=[pairs[i] for i in historic()[s]]
    points,draws=small_bootstrap(sample,s,10000)
    def calc(rates):
        return v.crossing(updated,rates[...,2:])-v.crossing(original,rates[...,:2])
    value=float(calc(points))
    estimates=calc(draws)
    valid=estimates[np.isfinite(estimates)]
    assert abs(value-(summary['loss_db']-baseline['loss_db']))<1e-10 and len(valid)>=9900
    return dict(shards=len(sample),delta_db=value,ci95_db=np.quantile(valid,[.025,.975]).tolist())


def hardware(label,path):
    root=OUT/'hardware'/label
    manifest=read(f'hardware/{label}/synth/manifest')
    snapshot=read(f'hardware/{label}/snapshot')
    assert snapshot['key']==key(path) and manifest['width_table_sha256']==digest(path)
    assert manifest['mapping']=='timing' and manifest['fanout']==3 and manifest['drive']==1
    assert snapshot['rtl']==manifest['rtl_sha256']
    for folder,hashes in [('rtl',snapshot['rtl']),('tb',snapshot['testbench'])]:
        for name,value in hashes.items():
            assert digest(root/folder/name)==value
    assert digest(root/'smoke/link_width_pkg.svh')==digest(root/'synth/link_width_pkg.svh')
    assert 'Found and reported 0 problems.' in (root/'synth/finish.log').read_text()
    area=read(f'hardware/{label}/synth/area')
    assert abs(area['total']-area['standard']-sum(macro['area'] for macro in area['macros'].values()))<1e-5
    cases={k:read(f'hardware/{label}/smoke/{k}') for k in ['awgn_9600_2_2','qs_7.5_4']}
    for r in cases.values():
        assert r['status']=='PASS' and int(r['decoded_bits'])==184*int(r['frames'])
        assert int(r['decisions'])==int(r['frames']) and int(r['energy_pairs'])==49*(1+int(r['frames']))
        assert int(r['max_decoder_cycles'])<24576*64
    widths=read('signals')[label]
    assert not widths['B_over'] and widths['A_over'] and widths['C_over']
    return dict(total_area=area['total'],total_decoded=sum(int(r['decoded_bits']) for r in cases.values()),
                quantisers=len(read(f'hardware/{label}/quantisers')),max_raw=max(widths['C_raw_over'].values()))


def holdout_result(label,path):
    details=read('freeze')['entries'][label]
    short=read('accept-robust/summary')
    assert short['bank']==101 and short['count']==3
    passed=short['results'][label]['passed']
    logs=[OUT/f'accept-parity/{label}.log',OUT/f'local-{label}-parity.log']
    for log in logs:
        assert log.read_text().count('PASS ')==4
    groups={}
    for suffix in ['-historic','','-full']:
        summary=read(label+suffix)
        assert summary['table']==key(path) and summary['bank']==60
        if suffix=='-historic':
            assert summary['shard_ids']==historic()
        elif not suffix:
            assert summary['shard_ids']=={s:list(range(n)) for s,n in COUNTS.items()}
        rows=summary['scenarios']
        for s,c in zip(m.SCENARIOS,details['centers']):
            r=rows[s]
            assert r['shards']==(120 if suffix=='-full' else COUNTS[s])
            assert r['offsets']==[v.offsets(0.,.18),v.offsets(c,.18)]
        ok=all(r['brackets'] and r['ci95_db'][1]<.4 for r in rows.values())
        groups[label+suffix]=dict(required_pass=bool(ok and passed),
                                   original_verify_pass=all(r['status']=='pass' for r in rows.values()),
                                   max_half_width=max(r['half_width_db'] for r in rows.values()),
                                   max_upper=max(r['ci95_db'][1] for r in rows.values()))
    tails=read('holdout-tail')[label]
    rows=read(label+'-historic')['scenarios']
    return dict(low_and_step=passed,parity_runs=8,groups=groups,
                versus_final_rx={s:paired_change(path,s,rows[s]) for s in m.SCENARIOS},
                tail_calls=sum(v['calls'] for s in tails.values() for v in s.values()),
                tail_errors=sum(v['tail_errors'] for s in tails.values() for v in s.values()),
                tail_min_active=min(v['min_active'] for s in tails.values() for v in s.values()))


if __name__=='__main__':
    paths=validate()
    data={label:hardware(label,path) for label,path in paths.items()}
    if '--hardware' not in sys.argv:
        cross=read('remote/wide-60')
        assert len(cross)==720 and not any(r['different'] or r['soft_differences'] for r in cross)
        for label,path in paths.items():
            data[label].update(holdout_result(label,path))
        data['wide_cross']=dict(shards=len(cross),soft_values=sum(r['soft_count'] for r in cross))
        m.write_json(OUT/'audit.json',data)
    print(json.dumps(data,indent=2))
