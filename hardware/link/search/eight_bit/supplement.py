"""Resolve individual thresholds and add absolute crossings to the E1 paired comparisons."""
from dispatch import *
from paired import crossing_group


def thresholds():
    use_server('e1-thresholds')
    controls={'agc.threshLo_only':[.32,1.34,1.28],'agc.threshHi_only':[.32,.35,.35]}
    crossing_group('e1-thresholds',{k:(read('tables/'+k),c) for k,c in controls.items()},56,52,.26)


def compare_wide():
    use_server('e1-wide')
    jobs=[job for s in m.SCENARIOS for x in v.offsets(0.,.26) for job in m.items(m.WIDE,s,x,52,0,56)]
    m.evaluate(jobs,8)
    rows={**read('e1-paired')['results'],**read('e1-thresholds')['results']}
    result={}
    for k,row in rows.items():
        a=m.BASE if k=='base' else OUT/'tables'/(k+'.json')
        assert key(a)==row['key']
        result[k]={}
        for s in m.SCENARIOS:
            right=row[s]['offsets'][1]
            center=sum(right)/2
            z=v.check(a,s,52,56,center,.26,10000)
            if s!='awgn':
                items=[job for x in right for job in m.items(a,s,x,52,0,56)]
                data=[json.loads(Path(job['output']).read_text()) for job in items]
                z['tail_errors']=sum(sum(r['errors'][16:]) for r in data)
                z['worst_call']=max(max(r['errors'][16:]) for r in data)
                z['tail_min_active']=min(min(r['active'][16:]) for r in data)
            result[k][s]=z
        m.write_json(OUT/'e1-absolute.json',dict(n=56,bank=52,results=result))
        print(k,[(s,z['brackets'],z.get('loss_db'),z.get('ci95_db')) for s,z in result[k].items()])


if __name__=='__main__':
    thresholds()
    compare_wide()
