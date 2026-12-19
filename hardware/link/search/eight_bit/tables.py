"""Format matched confidence intervals for the design note."""
from trials import *


def cell(p,ci,digits=4):
    if p is None or not ci:
        return '—'
    return f'{p:.{digits}f} [{ci[0]:.{digits}f}, {ci[1]:.{digits}f}]'


def row(label,*cols):
    print('| '+' | '.join(str(k) for k in (label,*cols))+' |')


def e1():
    ds={**read('e1-paired')['results'],**read('e1-thresholds')['results']}
    sel=read('selected')
    probe=read('diagnostic/summary')
    for k in NODES:
        name=k+'_only' if k in AGC else sel[k]
        fp=read('tables/'+name)['nodes'][k][1]
        if name in ds:
            data=ds[name]
            assert all(data[s]['bracket'] for s in m.SCENARIOS)
            cols=[cell(data[s]['delta'],data[s]['ci']) for s in m.SCENARIOS]
        else:
            data=read('agc-single' if k in AGC else 'e1')['results'][name]
            cols=[f"BER {data[s]['ber'][1]:.4g}" for s in m.SCENARIOS]
        a,h=probe[k].values()
        row('⟦'+k+'⟧',fp,*cols,
            f"{int(a['saturated'])}/{int(h['saturated'])}",f"{a['mean_lsb']:.4f}")


def one(label,*names):
    data=read(label)
    for k in names:
        z=data['results'][k]
        row(k,data['n'],*[cell(z[s]['loss'],z[s]['ci'],3) for s in m.SCENARIOS])


def two(label,names=None):
    d=read(label)
    rows=d.get('results',d)
    for k in (names or rows):
        z=rows[k].get('scenarios',rows[k])
        row(k,'/'.join(str(z[s]['shards']) for s in m.SCENARIOS),
            *[cell(z[s].get('loss_db'),z[s].get('ci95_db')) for s in m.SCENARIOS])


def formal_rows(labels):
    for k in labels:
        for ext in ('-historic','','-full'):
            z=read(k+ext)['scenarios']
            row(k+ext,'/'.join(str(z[s]['shards']) for s in m.SCENARIOS),
                *[cell(z[s].get('loss_db'),z[s].get('ci95_db')) for s in m.SCENARIOS])


if __name__=='__main__':
    if sys.argv[1]=='e1':
        e1()
    elif sys.argv[1]=='one':
        one(*sys.argv[2:])
    elif sys.argv[1]=='two':
        two(sys.argv[2],sys.argv[3:])
    elif sys.argv[1]=='formal':
        formal_rows(sys.argv[2:])
