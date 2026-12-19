"""Structural model deltas, distinct from the dual-macro STA measurement."""
from trials import *
import math

sys.path.insert(0, str(HERE.parents[1]/'cost'))
from link_structural_cost import estimate_structural_area, STRUCTURAL_MODEL_JSON
from structural_inventory import op_unit_area, build_inventory, _add_sum_w

MODEL_COST=json.loads(STRUCTURAL_MODEL_JSON.read_text())
METRICS=('logic_area','storage_area','total_area','inferred_mem_bits')


def model(cfg):
    base=estimate_structural_area(cfg,include_sensitivity=False)
    x=cfg.get('experiment',{})
    changes=[]
    def put(module,label,device,count,params):
        op=dict(module=module,label=label,device_class=device,count=count,params=params)
        op['area']=round(op_unit_area(op,MODEL_COST)*MODEL_COST['class_scales'].get(device,1),3)
        changes.append(op)
    def plus(block,name,n,a,b,c):
        sw,sf=_add_sum_w(*a,*b)
        put(block,name,'adder',n,dict(w=sw))
        put(block,name,'quantiser',n,dict(in_w=sw,in_f=sf,out_w=c[0],out_f=c[1]))
    def reg(block,name,n):
        put(block,name,'ff',n,dict(w=8,ff_type='dffe'))
    nodes=cfg['nodes']
    mode=x.get('agcMode',0)
    if mode>=2:
        pf=1+int(mode==4)
        if mode>=3:
            put('rx_agc','nonzero flag','ff',1,dict(w=1,ff_type='dffe'))
            put('rx_agc','nonzero detector proxy','comparator',1,dict(w=nodes['agc.sq'][0]))
        reg('rx_agc','partial',1)
        plus('rx_agc','replaced',-1,nodes['agc.acc'],nodes['agc.sq'],nodes['agc.acc'])
        plus('rx_agc','partial',1,[8,pf],nodes['agc.sq'],[8,pf])
        put('rx_agc','divide by 16','quantiser',1,dict(in_w=8,in_f=4+pf,out_w=8,out_f=0))
        plus('rx_agc','outer',1,[8,0],[8,0],[8,0])
    if x.get('nc',1024)!=1024:
        if x.get('segments',0) and x['nc']*x['segments']<24576:
            put('rx_searcher','defer publication to last chip','comparator',1,dict(w=15))
        for op in build_inventory(cfg):
            if op['node']=='search.cohScaled' and op['device_class']=='quantiser':
                params=op['params'].copy()
                put('rx_searcher','replaced','quantiser',-2,params.copy())
                params['in_f']=nodes['search.cohAcc'][1]+int(math.log2(x['nc']))
                put('rx_searcher','scale','quantiser',2,params)
    for path in ('pilot','rake'):
        f=nodes[path+'.acc']
        w,fp=nodes['finger.despread']
        incoming=[w+1,fp]
        shifts=[fp-f[1]]
        if x.get(path+'Group'):
            p=[8,x['partialF']]
            shifts=[fp-p[1],p[1]-f[1]]
            reg('rx_fingers',path+' partial',4)
            put('rx_fingers',path+' partial','mux',2,dict(k=2,w=8))
            plus('rx_fingers',path+' replaced',-2,f,incoming,f)
            plus('rx_fingers',path+' inner',2,p,incoming,p)
            plus('rx_fingers',path+' outer',2,f,p,f)
        if x.get('convergent'):
            for shift in shifts:
                if shift>0:
                    put('rx_fingers',path+' tie detection proxy','comparator',2,dict(w=shift))
                    put('rx_fingers',path+' round select proxy','mux',2,dict(k=2,w=1))
    base['corrections']=changes
    base['unadjusted']={k:base[k] for k in METRICS}
    for op in changes:
        mod=base['per_module'][op['module']]
        for row in (mod,base):
            for k in ('logic_area','total_area'):
                row[k]=round(row[k]+op['area'],3)
        for d in (mod['by_device_class'],base['per_device_class']):
            k=op['device_class']
            d[k]=round(d[k]+op['area'],3)
    return base


def delta(a,b):
    return {k:round(a[k]-b[k],3) for k in METRICS}


def compare(tables):
    reference=model(BASE)
    out={'final_rx':reference}
    for name,cfg in tables.items():
        row=model(cfg)
        row['delta']=delta(row,reference)
        row['delta_percent']=round(100*row['delta']['total_area']/reference['total_area'],4)
        row['by_module_delta']={k:delta(d,reference['per_module'][k]) for k,d in row['per_module'].items()}
        out[name]=row
    return out


def reduction():
    chosen=configure(e2a(),**{k:1 for k in AGC})
    fixed=configure(**{k:BASE['nodes'][k][1] for k in NODES})
    m.write_json(OUT/'area-controls.json',compare({'clamp_selected':chosen,'clamp_F':fixed}))
    ref=model(BASE)
    singles={}
    for k in NODES:
        solo=configure(**{k:chosen['nodes'][k]})
        singles[k]={'format':chosen['nodes'][k],'delta':delta(model(solo),ref)}
    m.write_json(OUT/'area-nodes.json',singles)


if __name__=='__main__':
    reduction()
    folder=m.WIDTHS/'eight_bit'
    m.write_json(OUT/'structural-area.json',compare({p.stem:json.loads(p.read_text()) for p in folder.glob('*.json')}))
