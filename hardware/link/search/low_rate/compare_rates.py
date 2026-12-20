"""Decompose AWGN rate changes into wide-link shift and extra quantization loss."""
from stats_low import *


def curves(rows,paths):
    n=rows['wide_f1']['n']
    pairs,_=paired(paths,range(n),'awgn')
    point,boot=exp.small_bootstrap(pairs,'awgn',10000)
    y=np.vstack([point,boot])
    x={}
    for i,(t,row) in enumerate(rows.items()):
        x[t]=crossing(row['db'],y[:,2*i:2*i+2])
        assert np.isclose(x[t][0],row['crossing']['value'])
    return x


def main():
    root=ROOT/'results/link-8bit'
    history=read(root/'e7/main.json')
    archive=read(R/'archive9600.json')
    key=m.table_key(m.WIDE)
    prior={'wide_f1':archive['awgn']['wide_f1']}
    paths=[root/'samples'/key/'80/9600/awgn'/f'{v:+.4f}' for v in [-.18,.18]]
    for t in TARGETS:
        x=history[t]['scenarios']['awgn']
        prior[t]=dict(db=[v+2.512 for v in x['offsets'][1]],crossing={'value':x['crossings_db'][1]})
        paths.extend([root/'samples'/history[t]['key']/'80/9600/awgn'/f'{v:+.4f}' for v in x['offsets'][1]])
    main=curves(prior,paths)
    rng=np.random.default_rng(120111)
    perm=np.r_[0,1+rng.permutation(10000)]
    main={t:a[perm] for t,a in main.items()}
    stat=lambda x:interval(x[0],x[1:])
    data=read(R/'full-l0.json')
    out={}
    for r in RATES:
        row=data[f'{r}-awgn']
        rows={t:row[t] for t in prior}
        paths=[]
        for t,z in rows.items():
            for db in z['db']:
                d=R/f'samples/l0/111/{t}/{r}/awgn/{db:.5f}'
                if not d.is_dir(): d=R/f'samples/l0-extra/111/{t}/{r}/awgn/{db:.5f}'
                paths.append(d)
        low=curves(rows,paths)
        w='wide_f1'
        shift=low[w]-main[w]
        out[r]=dict(n=[120,rows[w]['n']],wide_shift=stat(shift))
        for t in TARGETS:
            extra=(low[t]-low[w])-(main[t]-main[w])
            out[r][t]=dict(incremental_loss=stat(extra),total_shift=stat(low[t]-main[t]))
    out['tail_db']={r:10*np.log10((r/50)/(r/50-8)) for r in [9600,*RATES]}
    write(R/'rate-deltas.json',out)


if __name__=='__main__':
    main()
