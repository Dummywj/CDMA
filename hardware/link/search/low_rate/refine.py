"""Re-bracket the coefficient control and compare SRAM-compatible repairs."""
from screen_low import *


def coef_extra():
    old=read(R/'coarse.json')
    rows=read(R/'coarse-stats.json')
    path=R/'coef-extra.json'
    more=[]
    for s in SCENES:
        for t in TARGETS:
            z=rows[f'2400-{s}'][t+'/coef']
            if not z['bracket']:
                assert z['ber'][1]>.001
                db=z['db'][1]+(.78 if s=='awgn' else .52)
                more.append(point(t,2400,s,db,36,{'coef':variants(t,2400)['coef']}))
    if not path.exists():
        write(path,dict(label='coef-extra',bank=old['bank'],hashes=old['hashes'],stamp=stamp(),
                        points=more,reason='Coefficient control missing upper bracket'))
    plan=read(path)
    assert plan['points']==more
    run(plan)
    result={}
    for p in more:
        t,s=p['table'],p['scene']
        ps=[x for x in old['points'] if x['rate']==2400 and x['table']==t and x['scene']==s]
        folders=[directory(old,x) for x in ps]+[directory(plan,p)]
        pairs,tails=paired(folders,range(36),s)
        k=len(ps[0]['options'])
        i=list(ps[0]['options']).index('coef')
        selection={t:[(ps[0]['db'],0),(ps[1]['db'],k)],
                   t+'/coef':[(ps[1]['db'],k+i),(p['db'],2*k)]}
        subset=[0,k,k+i,2*k]
        pairs=[(a,b[:,subset],c) for a,b,c in pairs]
        keys={t:[(x,subset.index(i)) for x,i in g] for t,g in selection.items()}
        z=evaluate(pairs,[tails[i] for i in subset],keys,s,t)[t+'/coef']
        print(t,s,z['ber'],z['bracket'],z['loss'],flush=True)
        result[f'{s}-{t}']=z
    write(R/'coef-extra-stats.json',result)


def low_cost(t,r):
    original=option(t)
    original['gain']=0
    options={'base':original}
    one=change(original,down=1)
    options['one']=one
    for depth in [40,42,44,45,46]:
        if depth==46 and r==4800: continue
        options[f'z{depth}']=change(original,depth=depth)
        options[f'd{depth}']=change(one,depth=depth)
    options['d45m']=change(one,depth=45,metric=7)
    options['d45sym']=change(one,depth=45,sym=[7,7])
    for gain in [5,6,7,-2,-4,-6]:
        for depth in [original['vit'][-1],45]:
            options[f'g{gain}t{depth}']=change(original,gain=gain,depth=depth)
    return options


def bounds(t,r,s):
    z=read(R/'full-l0.json')[f'{r}-{s}']['wide_f1']['crossing']['value']
    if t=='wide_f1': return z-.18,z+.18
    if s=='awgn':
        return (z+.04,z+.53) if r==4800 else (z-.06,z+.46)
    return z+.12,z+.57


def refine():
    remote.sync([HERE/'lr_tail.m'])
    plan=plan_screen('fine',115,bounds,104,low_cost)
    run(plan)
    analyze_screen('fine')


if __name__=='__main__':
    import sys
    for label in sys.argv[1:]:
        if label=='coef': coef_extra()
        elif label=='fine': refine()


def margins():
    # Confirm the two area40 cells nearest the limit on the fine grid.
    points=[]
    for r,s,c in [(4800,'qs7',15.04),(2400,'qs75',14.76)]:
        for t in ['wide_f1','area40']:
            opts={'base':option(t)}
            center=c
            if t=='area40':
                center+=.36
                opts={k:v for k,v in low_cost(t,r).items() if k in
                      ['base','d44','d45','g5t45','g6t45','d45sym','one','z45']}
                opts['g5t44']=change(opts['g5t45'],depth=44)
                opts['g6t44']=change(opts['g6t45'],depth=44)
            for db in [center-.18,center+.18]:
                points.append(point(t,r,s,db,256,opts))
    plan=freeze('margin',116,points)
    run(plan)
    report('margin')
