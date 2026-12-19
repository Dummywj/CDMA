"""Search the small-memory frontier after the AGC recovery tests."""
from minimal import *
from accept import independent
import math


def narrow():
    groups={}
    base=read('tables/short_3_1.4_pilot_v4_8_40_6')
    exact={'mf.product':[7,5],'search.input':[4,0],'search.despread':[5,0],'search.sq':[6,3],
           'pilot.shift':[7,7],'pilot.scaleCoef':[6,6],'rake.shift':[7,7]}
    small=configure(base,**exact)
    for mode,p in [(3,1.25),(3,1.32),(3,1.4),(3,1.46),(4,1.25),(4,1.35)]:
        groups[f'lean_{mode}_{p}']=configure(small,agcMode=mode,targetPower=p,**{'agc.sq':[6,1+int(mode==4)]})
    for p in [1.3,1.4]:
        for name,y in {
            'adc':{'adc.out':[7,5],'mf.input':[7,5]},
            'out':{'mf.out':[6,4]},
            'noise':{'mf.out':[6,3]},
            'mf':{'mf.coef':[8,8]},
            'group':{'pilotGroup':8,'rakeGroup':8,'partialF':4},
            'short':{'segments':20},
            'extended':{'segments':28},
            'unbiased':{'convergent':0},
            'cost':{'mf.input':[5,3],'mf.out':[6,3],'pilotGroup':8,'rakeGroup':8,'partialF':4},
            'sharp':{'mf.product':[8,6],'mf.acc':6,'mf.out':[7,5],'pilotGroup':8,'rakeGroup':8,'partialF':4},
        }.items():
            groups[f'lean_{p}_{name}']=configure(small,targetPower=p,**y)
    return groups


def prove():
    sys.path.insert(0,str(HERE.parents[1]/'scripts'))
    from gen_width_pkg import compute_is95_taps,fx_quant_signed_int,PILOT_AMP
    a=read('tables/short_3_1.4_pilot_v4_8_40_6')['nodes']
    b=narrow()['lean_3_1.4']['nodes']
    def cast(x,spec):
        return fx_quant_signed_int(x,*spec)/2**spec[1]
    def out(t,s):
        return [cast(cast(i/256,t[s+'.shift'])*cast(1/(math.sqrt(2)*amp),t[s+'.scaleCoef']),t[s+'.sym'])
                for i in range(-128,128) for amp in ([PILOT_AMP] if s=='pilot' else [1,1/math.sqrt(2),.5])]
    def fir(t):
        return [cast(i/16*cast(c,t['mf.coef']),t['mf.product']) for i in range(-32,32) for c in compute_is95_taps()]
    def des(t):
        vals={cast(i/16,t['search.input']) for i in range(-64,64)}
        return sorted((u,v,sign,cast(u+sign*v,t['search.despread'])) for u in vals for v in vals for sign in (-1,1))
    def sq(t):
        return [cast((i*i+j*j)/1024,t['search.sq']) for i in range(-32,32) for j in range(-32,32)]
    counts={}
    for name,func in [('mf',fir),('search',des),('square',sq),('pilot',lambda t:out(t,'pilot')),('rake',lambda t:out(t,'rake'))]:
        left,right=func(a),func(b)
        assert left==right,name
        counts[name]=len(left)
    m.write_json(OUT/'lean-exact.json',dict(counts=counts,differences=0))


def area_trials():
    prove()
    options=[(4,8,d,6) for d in (36,38,39,40,41,42,44,48)]+[(5,9,40,7)]
    sweep_decoder('lean',narrow(),65,16,options)
    shortlist('lean')


def pure_trial():
    label='long_0.117_3_v5_11_192_7'
    short='long_0.117_4_v5_11_36_7'
    stress('long-stress',read_tables([label,short]),103,3)
    independent('width-cross',{label:[.08,.32,.32],short:[.35,.46,.46]},56,64)


if __name__=='__main__':
    for arg in sys.argv[1:]:
        {'lean':area_trials,'width':pure_trial,'proof':prove}[arg]()
