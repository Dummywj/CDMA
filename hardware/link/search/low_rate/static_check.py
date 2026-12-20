"""Enumerate the original and proposed soft codes and unified SRAM addresses."""
from measure_low import *


def sat(x,n):
    return min((1<<(n-1))-1,max(-(1<<(n-1)),x))


def rounded(x,shift):
    return (x+(1<<(shift-1)))>>shift if shift else x


def code(x):
    return sat((-x)>>1,4)+8


def checks(t,r,depth,gain):
    n=r//50
    rep=9600//r
    old=option(t)
    assert old['pre']==old['post']==[5,9] and old['rep'][0]==8 and old['vit'][:4]==[4,8,5,6]
    delta=old['rep'][1]-9
    states={0}
    for i in range(rep):
        states={x+y for x in states for y in range(-16,16)}
        assert all(sat(x<<delta,8)==x<<delta for x in states)
    for x in states:
        assert code(sat(x,5))==code(x)
        if rep>1:
            assert gain in [4,5,6]
            a=x+(x>>(7-gain) if gain>4 else 0)
            assert a==sat(a,8)
            z=sat(rounded(a,1),5)
            assert z==sat(rounded(gain*x,3),5)
            if gain==4: assert code(z)==sat((-x)>>2,4)+8
        else:
            assert x==sat(x,5)
    d=depth if rep>1 else old['vit'][-1]
    assert d<=n and d<64 and d*8<=384
    survivors=set(range(d*8))
    metrics=set(range(384,512))
    mask=0 if rep==1 else (32 if d==44 else 56)
    soft={320+(i^mask) for i in range((n+3)//4)}
    assert len(soft)==(n+3)//4 and not (soft&survivors or soft&metrics or metrics&survivors)
    assert max(soft|metrics|survivors)<512
    return dict(n_total=n,n_payload=n-8,depth=d,old_depth=old['vit'][-1],
                rep=rep,range_512=[min(states),max(states)],range_rep=[min(states)<<delta,max(states)<<delta],
                cases=len(states),gain_over_8=gain if rep>1 else 8,discard_alignment_bits=delta,mask=mask,
                survivor=[min(survivors),max(survivors)],soft_words=sorted(soft),metric=[384,511],
                trace_groups=max(1,n-d),after_load_bound=1100*n+max(1,n-d)*(4*d+1)+4*(n-8)+4,
                non_macro_extra_bits=256*(depth-old['vit'][-1]))


def verify(depth,gains):
    z=read(TABLES['area40'])
    widths={k:v[0] for k,v in z['nodes'].items()}
    for k in ['q','branchWidth','metricWidth']:
        widths['vit.'+k]=z['vit'][k]
    widths['vit.pathSum']=1+max(z['vit']['branchWidth'],z['vit']['metricWidth'])
    assert len(widths)==41 and max(widths.values())<=8
    result={t:{r:checks(t,r,depth,gains.get(r,8)) for r in [9600,*RATES]} for t in TARGETS}
    result.update(widths=widths,cycles_frame=78643200//50)
    write(R/'static-check.json',result)
    return result
