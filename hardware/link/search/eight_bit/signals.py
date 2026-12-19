"""Static signed datapath widths, before logic optimization or SRAM packing."""
from area import *
from structural_inventory import _add_sum_w


def trace(cfg):
    nodes=cfg['nodes']
    x=cfg.get('experiment',{})
    vit=cfg['vit']
    logic,registers,quant={},{},{}
    def emit(label,w,reg=False):
        logic[label]=w
        if reg:
            registers[label]=w
    def q(name,a,b,shift=0):
        iw,inf=a
        ow,outf=b
        d=inf+shift-outf
        raw=2+max(iw+max(0,-d),ow+max(0,d))
        quant[name]=dict(width=raw,source=[iw,inf+shift],dest=b,right_shift=d)
    def add(name,a,b,z):
        w,f=_add_sum_w(*a,*b)
        emit(name,w)
        q(name,[w,f],z)
    def prod(name,a,b,z,reg=False):
        emit(name,a[0]+b[0],reg)
        q(name,[a[0]+b[0],a[1]+b[1]],z)
    def square(name,a,z,reg=False):
        w,f=a
        emit(name+' products',2*w,reg)
        emit(name+' sum',2*w+1)
        q(name,[2*w+1,2*f],z)

    n=nodes.__getitem__
    q('agc.det',n('adc.out'),n('agc.detector'))
    square('agc.sq',n('agc.detector'),n('agc.sq'),True)
    if x.get('agcMode',0)>=2:
        pf=1+int(x['agcMode']==4)
        add('agc.partial',[8,pf],n('agc.sq'),[8,pf])
        q('agc.segment',[8,pf],[8,0],4)
        add('agc.next_energy',[8,0],[8,0],[8,0])
    else:
        add('agc.next_energy',n('agc.acc'),n('agc.sq'),n('agc.acc'))
    emit('agc.compare',max(n(k)[0] for k in AGC))

    q('mf.input',n('adc.out'),n('mf.input'))
    prod('mf.raw_i/q',n('mf.input'),n('mf.coef'),n('mf.product'),True)
    w,f=n('mf.acc')
    p=n('mf.product')[0]+max(0,f-n('mf.product')[1])
    emit('mf.da/db/dc/dc_q',p,True)
    q('mf.qa/b/c',n('mf.product'),[p,f])
    add('mf.lb/hb/lc/hc',[w,0],[p,0],[w,0])
    emit('mf.ab/delta/lower/upper/addend',max(w,p)+2,True)
    emit('mf.base/total',max(w,p)+2)
    q('mf.out',n('mf.acc'),n('mf.out'))

    for block in ('search','finger'):
        w,f=n(block+'.input')
        q(block+'.input',n('mf.out'),[w,f])
        emit(block+'.sign',w+1)
        add(block+'.PN',[w+1,f],[w+1,f],n(block+'.despread'))
    add('search.cohAcc',n('search.cohAcc'),n('search.despread'),n('search.cohAcc'))
    q('search.cohScaled',n('search.cohAcc'),n('search.cohScaled'),int(math.log2(x.get('nc',1024))))
    square('search.sq',n('search.cohScaled'),n('search.sq'))
    inst,avg,diff,step,floor=[n('search.'+k) for k in ['instEnergy','avgEnergy','iirDiff','iirStep','floorSum']]
    add('search.inst',inst,n('search.sq'),inst)
    q('search.avg_seed',inst,avg)
    add('search.diff',inst,avg,diff)
    emit('search.step_raw',diff[0]+2)
    q('search.step',[diff[0]+2,diff[1]+3],step)
    add('search.IIR',avg,step,avg)
    add('search.floor',floor,avg,floor)
    emit('search.counted_energy',avg[0]+7,True)
    cf=max(avg[1],floor[1])
    emit('search.scaled_counted_energy/scaled_floor/11x/13x',max(avg[0]+cf-avg[1]+10,floor[0]+cf-floor[1]+4))
    emit('search.ref_peak/ref_cur/reass_peak/reass_min',avg[0]+5)

    w,f=n('finger.despread')
    emit('finger.pilot_chip/traffic_chip',w+1,True)
    blocks=['pilot','rake']
    shared=sum(max(n(b+'.'+op)[0] for b in blocks) for op in ('shift','scaleCoef'))
    emit('finger.product',shared,True)
    for b in blocks:
        incoming=[w+1,f]
        if x.get(b+'Group'):
            part=[8,x['partialF']]
            add(b+'.partial',part,incoming,part)
            incoming=part
        acc=n(b+'.acc')
        add(b+'.acc',acc,incoming,acc)
        q(b+'.shift',acc,n(b+'.shift'),6)
        q(b+'.scale',[shared,n(b+'.shift')[1]+n(b+'.scaleCoef')[1]],n(b+'.sym'))
    w,f=n('pilot.sym')
    emit('pilot.add_b',w+1)
    add('pilot.maAcc',n('pilot.maAcc'),[w+1,f],n('pilot.maAcc'))
    q('pilot.hHat',n('pilot.maAcc'),n('pilot.hHat'),7)

    hw,hf=n('pilot.hHat')
    rw,rf=n('rake.sym')
    emit('rake.product/real_product/imag_product',hw+rw,True)
    emit('rake.product_sum',hw+rw+1)
    q('rake.weighted',[hw+rw+1,hf+rf],n('rake.weighted'))
    operands=[n('rake.'+s) for s in ['weighted','mrc','repAcc','soft']]
    f=max(a[1] for a in operands)
    w=max(a[0]+f-a[1] for a in operands)+1
    emit('rake.acc_a/acc_b/acc_sum',w)
    for b in ('rake.mrc','rake.repAcc'):
        q(b,[w,f],n(b))
        q(b+'.soft',n(b),n('rake.soft'))

    w,f=n('rake.soft')
    emit('vit.neg_soft/centered',w+1)
    assert f-vit['shift']+vit['q']<54
    q('vit.soft_clip',[w+1,min(0,f-vit['shift'])],[vit['q'],0])
    emit('vit.pathSum',max(vit['branchWidth'],vit['metricWidth'])+1)
    emit('vit.metric_with_valid',vit['metricWidth']+1,True)
    widths={k:w for k,(w,f) in nodes.items()}
    widths.update({k:vit[k] for k in ['q','branchWidth','metricWidth']})
    widths['pathSum']=logic['vit.pathSum']
    wide=lambda entries:{k:w for k,w in entries.items() if w>8}
    threshold={k: min((1<<(n(k)[0]-1))-1,math.floor(.5+2**n(k)[1]*cfg['agc']['targetPower']*
                   cfg['agc']['blockSamples']/(16 if x.get('agcMode') else 1)*10**(d*cfg['agc']['stepDb']/20)))
                   for k,d in [('agc.threshLo',-1),('agc.threshHi',1)]}
    return dict(nodes=widths,agc_threshold_codes=threshold,registered=registers,exact=logic,quantisers=quant,
                A_over=wide({**widths,**registers}),B_over=wide(widths),C_over=wide({**widths,**logic}),
                C_raw_over=wide({k:v['width'] for k,v in quant.items()}))


if __name__=='__main__':
    files=sorted((m.WIDTHS/'eight_bit').glob('*.json'))
    data={p.stem:trace(json.loads(p.read_text())) for p in [m.BASE,*files]}
    assert all(not data[p.stem]['B_over'] for p in files)
    m.write_json(OUT/'signals.json',data)
