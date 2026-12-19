"""Collect rates for early-stopped trials and metadata for the static budget."""
from checks import *


def alignment():
    results={}
    for s,c in zip(m.SCENARIOS,[.320,.318,.320]):
        spec=[(p,x) for p,center in [(m.WIDE,0.),(m.BASE,c)] for x in v.offsets(center,.18)]
        pairs=m.read_pairs(spec,s,60,120)
        a=m.point_and_bootstrap(pairs,s,10000)
        b=small_bootstrap(pairs,s,10000)
        same=[np.array_equal(x,y) for x,y in zip(a,b)]
        assert len(pairs)==120 and all(same)
        results[s]=[len(pairs),same]
    m.write_json(OUT/'bootstrap-check.json',results)


def failed():
    cases={'e1':['search.cohAcc_0','search.cohAcc_1','search.cohAcc_2','agc.acc_1','agc.acc_0'],
           'agc-single':['agc.acc_only','agc_unsigned'],
           'e2':['e2a','e2a_strict'],
           'individual':['search128_0_6','search256_1_3','search512_0_4']}
    results={}
    for label,names in cases.items():
        data=read(label)
        for name in names:
            n=data['n']
            path=OUT/'tables'/(name+'.json')
            result={'source':label,'n':n,'bank':data['bank'],'offset':data['offset']}
            for s in m.SCENARIOS:
                pairs=m.read_pairs([(a,data['offset']) for a in (m.BASE,path)],s,data['bank'],n)
                p,b=small_bootstrap(pairs,s,10000)
                row=data['results'][name][s]
                assert np.isclose(row['ber'][1],p[1])
                result[s]=dict(ber=p[1],ci=np.quantile(b[:,1],[.025,.975]).tolist(),
                               local_delta=row['delta'],local_ci=row['delta_ci'],
                               tail_max=row.get('tail_max'),tail_min_active=row.get('tail_min_active'))
            results[name]=result
    m.write_json(OUT/'early.json',results)


def metadata():
    base=read('baseline-historic')
    data=dict(working_points=m.SCENARIOS,seed_bootstrap=20261123,shards=COUNTS,
              original_table_key=base['table'],ids=historic(),
              alignment_checks=read('bootstrap-check'),
              screen_banks={},edges=m.EDGES+[11,14,17,20],counts=m.COUNTS+[1,1,1,1],
              timing_source='ai_docs/design/link-rx-timing.md',area_source='docs/results/14-link-timing.md',
              baseline_sta_um2=698917,sram22_macros_um2=322237,
              cycles={'sample':16,'chip':64,'frame':24576*64,'agc_end':5,'finger_max':34,'mf_latency':23,
                      'searcher64':229,'searcher_budget':256})
    for label in ('e1','e1-more','agc-single','e2','individual','low','mix','short','tune','extra',
                  'extra-depth','refine-long','refine-small','refine-quality','agc-activity','only',
                  'confirm-quality','lean'):
        if (OUT/(label+'.json')).exists():
            t=read(label)
            data['screen_banks'][label]=dict(bank=t['bank'],n=t['n'],tables=len(t['results'])-1)
    m.write_json(OUT/'metadata.json',data)


if __name__=='__main__':
    alignment()
    failed()
    metadata()
