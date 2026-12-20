"""Instrument the slow reference without changing its default arithmetic."""
from measure_low import *
from build_low import OLD
from concurrent.futures import ThreadPoolExecutor


def instrument():
    ref=(OLD/'eight_ref.m').read_text().replace('eight_ref(cfg)','lr_ref(cfg)')
    ref=ref.replace('[decBits, softComb] = link_fx_decode_frame(', '[decBits, softComb, rep, code] = lr_ref_decode(')
    ref=ref.replace('softComb = zeros(2 * nTotal, 1);', '''softComb = zeros(2 * nTotal, 1);
                rep=softComb; code=softComb+2^(cfg.vit.q-1);''')
    ref=ref.replace('softAllStore(:, mIdx) = softComb;', '''softAllStore(:, mIdx) = softComb;
                probe.allBits(:,mIdx)=decBits;
                probe.w(:,:,mIdx)=double(wRe);
                probe.z(:,:,mIdx)=double(zFx);
                probe.h(:,:,mIdx)=double(hFx);
                probe.m(:,mIdx)=double(mrcFx);
                probe.pre(:,mIdx)=soft;
                probe.rep(:,mIdx)=rep;
                probe.code(:,mIdx)=code;''').replace('out.softAllStore = softAllStore;','out.lr=probe; out.softAllStore = softAllStore;')
    (MODEL/'lr_ref.m').write_text(ref)
    dec=(ROOT/'matlab/link_fx/link_fx_decode_frame.m').read_text().replace(
        '[decoded, softCombined, vitInfo] = link_fx_decode_frame(', '[decoded, softCombined, rep, code] = lr_ref_decode(')
    dec=dec.replace("sOut = fx_quant(sFx, fIn, 'rake.soft');", """rep=double(sFx).';
        if isfield(cfg.lr,'gain') && cfg.lr.gain
            assert(ismember(cfg.lr.gain,[5 6]));
            f=fx_fmt(8,9,'round','floor');
            s=fx_quant(sFx,f,'lr.integer');
            u=fx_shift(s,cfg.lr.gain-7,f,'lr.fraction');
            t=fx_add(s,u,f,'lr.sum');
            sOut=fx_shift(t,-1,fIn,'rake.soft');
        elseif cfg.lr.down
            sOut=fx_shift(sFx,-cfg.lr.down,fIn,'rake.soft');
        else
            sOut=fx_quant(sFx,fIn,'rake.soft');
        end""")
    dec=dec.replace('vitInfo = struct();',"""if R==1, rep=softCombined; end
L=2^cfg.vit.q-1;
code=fx_quant(L/2-pow2(softCombined,cfg.vit.shift),fx_fmt(cfg.vit.q,0,'signed',false),'lr.code');
vitInfo = struct();""")
    (MODEL/'lr_ref_decode.m').write_text(dec)


def parity(label,settings,cross=False):
    instrument()
    def check(table):
        folder=R/label
        folder.mkdir(exist_ok=True,parents=True)
        path=folder/f'{table}.json'
        cases=[dict(rate=r,opt=settings(table,r),old=option(table)) for r in [9600,*RATES]]
        assert cases[0]['opt']==option(table)
        task=dict(table=str(TABLES[table]),cases=cases)
        if cross: task['dump']=str(path.with_suffix('.bin'))
        write(path,task)
        cmd=f"addpath('{HERE}');lr_parity('{path}')"
        with path.with_suffix('.log').open('w') as log:
            slot.run(['matlab','-singleCompThread','-batch',cmd],cwd=ROOT,stdout=log,stderr=log,check=True)
        assert path.with_suffix('.log').read_text().count('PASS ')==12
    with ThreadPoolExecutor(4) as pool:
        list(pool.map(check,TABLES if label=='baseline-parity' else TARGETS))
    if cross:
        remote.sync([HERE/'lr_parity.m',HERE/'lr_tail.m',HERE/'lr_paths.m',*MODEL.glob('lr_ref*.m')])
        def check_server(t):
            original=R/label/f'{t}.json'
            path=R/(label+'-server')/f'{t}.json'
            item=read(original)
            item['dump']=str(path.with_suffix('.bin'))
            write(path,json.loads(json.dumps(item).replace(str(ROOT),str(remote.DEST))))
            remote.sync([path])
            cmd=f"addpath('{HERE.relative_to(ROOT)}');lr_parity('{path.relative_to(ROOT)}')"
            remote.ssh('nice -n 10 matlab -singleCompThread -batch '+shlex.quote(cmd)+
                       ' >'+str(path.with_suffix('.log').relative_to(ROOT))+' 2>&1')
            remote.sync([path.with_suffix('.log'),path.with_suffix('.bin')],ROOT)
            assert path.with_suffix('.log').read_text().count('PASS ')==12
            a,b=[p.with_suffix('.bin') for p in [original,path]]
            assert a.stat().st_size>0 and a.read_bytes()==b.read_bytes()
            return dict(table=t,bytes=a.stat().st_size,local=sha(a),server=sha(b))
        with ThreadPoolExecutor(2) as pool:
            write(R/(label+'-cross.json'),list(pool.map(check_server,TARGETS)))


if __name__=='__main__':
    parity('baseline-parity',lambda t,r:option(t))
