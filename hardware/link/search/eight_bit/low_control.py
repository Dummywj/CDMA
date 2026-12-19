"""Measure the current design at the low rates on the seeds used for area40."""
from depth40 import *


if __name__=='__main__':
    use_server('e7-low-control')
    for bank,count in [(101,3),(105,8)]:
        jobs=[item for rate in (4800,2400) for s in m.SCENARIOS
              for item in m.items(m.BASE,s,0.,bank,0,count,rate)]
        m.evaluate(jobs,8)
        rows={rate:{s:{name:robust.low_rate(path,bank,rate,s,count)
                       for name,path in [('final_rx',m.BASE),('area40',NEW),('wide_f1',m.WIDE)]}
                    for s in m.SCENARIOS} for rate in (4800,2400)}
        m.write_json(E7/f'low-control-{bank}.json',rows)
        for rate,scenarios in rows.items():
            for s,r in scenarios.items():
                print(bank,rate,s,r['wide_f1']['bits'],{k:(x['errors'],round(x['ber'],6)) for k,x in r.items()},flush=True)
