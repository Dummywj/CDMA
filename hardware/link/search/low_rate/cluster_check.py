"""Sensitivity only: link AWGN bit/noise streams sharing an initial seed."""
from audit_low import *


def clustered(label):
    records,dirs=load_grid(label)
    rows=records['2400-awgn']
    tables=list(rows)
    paths=[dirs[2400,'awgn',t,x] for t in tables for x in rows[t]['db']]
    n=rows['wide_f1']['n']
    assert n==800
    pairs,_=paired(paths,range(n),'awgn')
    rates=m.grouped_rates(pairs,'awgn')[0][1]
    stride=100000//200
    linked=n-stride
    blocks=[rates[:linked]+rates[stride:],rates[linked:stride]]
    rng=np.random.default_rng(20261123)
    draws=np.zeros((10000,rates.shape[1]))
    for block in blocks:
        for i in range(0,len(draws),50):
            idx=rng.integers(0,len(block),size=(50,len(block)))
            draws[i:i+50]+=block[idx].sum(axis=1)/n
    curves={t:crossing(rows[t]['db'],draws[:,2*i:2*i+2]) for i,t in enumerate(tables)}
    return {t:interval(rows[t]['loss']['value'],curves[t]-curves['wide_f1']) for t in tables[1:]}


if __name__=='__main__':
    result={label:clustered(label) for label in ['l0','l3']}
    write(R/'cluster-check.json',result)
    print(result)
