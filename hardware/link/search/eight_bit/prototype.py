"""Create isolated RTL and verification snapshots for frozen configurations."""
from accept import *
import re
import math
import shutil
import importlib.util
import resource
import xml.etree.ElementTree as ET


LINK=HERE.parents[1]
RTL=LINK/'rtl'
STA=LINK/'sta'
TB=LINK/'tb/top'
HW=OUT/'hardware'


def replace(text,old,new):
    assert text.count(old)==1,old
    return text.replace(old,new)


def detector_rtl(text,cfg):
    mode=cfg['experiment']['agcMode']
    assert mode in (3,4)
    pf=1+int(mode==4)
    group=6-pf
    assert cfg['nodes']['agc.acc']==[8,0] and cfg['nodes']['agc.sq'][1]==pf
    threshold=trace(cfg)['agc_threshold_codes']
    for signal,k in [('LO','agc.threshLo'),('HI','agc.threshHi')]:
        text=replace(text,'`AGC_THRESH_'+signal+'_Q',f"8'sd{threshold[k]}")
    text=replace(text,'POWER, ACCUMULATE, DECIDE','POWER, ACCUMULATE, SEGMENT, DECIDE')
    i=text.index('    fx_add_s #(')
    j=text.index('    always_ff',i)
    text=text[:i]+f"""    logic signed [7:0] partial, next_partial, increment;
    logic seen;
    fx_add_s #(8,{pf},`W_AGC_SQ,`F_AGC_SQ,8,{pf})
        segment_sum (.a(partial), .b(sample_power), .y(next_partial));
    fx_shift_s #(8,{pf},-4,8,0)
        segment_scale (.a(partial), .y(increment));
    fx_add_s #(8,0,8,0,8,0)
        energy_accumulate (.a(energy), .b(increment), .y(next_energy));

"""+text[j:]
    text=replace(text,"            block_count  <= '0;", """            block_count  <= '0;
            partial      <= '0;
            seen         <= 1'b0;""")
    i=text.index('                ACCUMULATE: begin')
    j=text.index('                DECIDE: begin',i)
    text=text[:i]+f"""                ACCUMULATE: begin
                    partial <= next_partial;
                    seen <= seen || sample_power > 0;
                    block_count <= block_count + 1'b1;
                    if (&block_count[{group-1}:0])
                        state <= SEGMENT;
                    else
                        state <= IDLE;
                end
                SEGMENT: begin
                    energy <= next_energy;
                    partial <= '0;
                    if (block_count == 0)
                        state <= DECIDE;
                    else
                        state <= IDLE;
                end
"""+text[j:]
    return replace(text,"if (!block_frozen && energy > '0) begin",
                   "seen <= 1'b0;\n                    if (!block_frozen && (seen || energy > '0)) begin")


def convergent(text):
    q=text[text.index('module fx_quant_s'):text.index('module fx_add_s')]
    a=text[text.index('module fx_add_s'):text.index('module fx_sub_s')]
    q=replace(q,'module fx_quant_s','module fx_quant_even')
    q=replace(q,'(ext_in + half) >>> SH',"(ext_in + half - (ext_in[SH] ? RAW_W'(0) : RAW_W'(1))) >>> SH")
    a=a.replace('fx_add_s','fx_add_even').replace('fx_quant_s','fx_quant_even')
    i=text.index('`endif // FX_PRIMITIVES_SV')
    return text[:i]+q+a+text[i:]


def snapshot(folder,cfg):
    x=cfg.get('experiment',{})
    nc=x.get('nc',1024)
    segments=x.get('segments',24576//nc)
    sweep=nc*segments
    assert sweep<=24576 and not x.get('reverse')
    assert not x.get('pilotGroup') and not x.get('rakeGroup')
    rtl=folder/'rtl'
    rtl.mkdir(exist_ok=True,parents=True)
    files={p.name:p.read_text() for p in RTL.glob('*.sv*') if p.name!='link_width_pkg.svh'}
    if x.get('agcMode',0):
        files['rx_agc.sv']=detector_rtl(files['rx_agc.sv'],cfg)
    if nc!=1024 or segments!=24:
        files['rx_top.sv']=replace(files['rx_top.sv'],'rx_searcher #(',
            f'rx_searcher #(.COH_LOG2({int(math.log2(nc))}), .SEGMENTS({segments}), ')
    if sweep<24576:
        files['rx_searcher.sv']=replace(files['rx_searcher.sv'],'PUBLISH: begin',
                    "PUBLISH: if (srch_chip_valid && srch_chip_idx == 15'd24575) begin")
    if x.get('convergent'):
        files['fx_primitives.sv']=convergent(files['fx_primitives.sv'])
        assert files['rx_fingers.sv'].count('fx_add_s #(')==2
        files['rx_fingers.sv']=files['rx_fingers.sv'].replace('fx_add_s #(','fx_add_even #(')
    for name,s in files.items():
        (rtl/name).write_text(s)
    tb=folder/'tb'
    tb.mkdir(exist_ok=True)
    script=(TB/'export_top.m').read_text()
    script=replace(script,"root = fullfile(tbDir, '..', '..', '..', '..');",
        """root = getenv('EIGHT_ROOT');
addpath(fullfile(root,'hardware/link/search/eight_bit'),fullfile(root,'results/link-8bit/model'));""")
    script=replace(script,"fullfile(root, 'matlab', 'link_fx', 'link_fx_run.m')",
        "fullfile(root, 'results/link-8bit/model', 'eight_ref.m')")
    script=replace(script,'function out = link_fx_run(cfg)','function out = eight_ref(cfg)')
    script=replace(script,'cfg = link_fx_config(opts);','cfg = eight_config(opts);')
    bench=(TB/'tb_rx_top.sv').read_text()
    if sweep<63*64:
        # The extra 63 symbols needed to flush pilot MA include a full short scan.
        script=replace(script,'nSweeps = frames;','nSweeps = frames+1;')
        script=replace(script,"write_matrix('decisions', decisions);","write_matrix('decisions', decisions(1:frames,:));")
        bench=replace(bench,"expected_energy = frames * int'(cfg_search_win_len);",
                      "expected_energy = (frames+1) * int'(cfg_search_win_len);")
    (tb/'export_top.m').write_text(script)
    (tb/'tb_rx_top.sv').write_text(bench)
    m.write_json(folder/'snapshot.json',dict(key=key(cfg),agc=trace(cfg)['agc_threshold_codes'],
                 nc=nc,segments=segments,rtl={p.name:digest(p) for p in rtl.glob('*.sv*')},
                 testbench={p.name:digest(p) for p in tb.glob('*')}))


def module(path):
    sys.path.insert(0,str(path.parent))
    spec=importlib.util.spec_from_file_location(path.stem,path)
    obj=importlib.util.module_from_spec(spec)
    spec.loader.exec_module(obj)
    return obj


def smoke(folder,path,label):
    reg=module(TB/'regression.py')
    reg.TB=folder/'tb'
    reg.RTL=folder/'rtl'
    reg.SOURCES=[reg.RTL/p.name for p in reg.SOURCES[:-1]]+[reg.TB/'tb_rx_top.sv']
    directory=folder/'smoke'
    directory.mkdir(exist_ok=True)
    subprocess.run([sys.executable,LINK/'scripts/gen_width_pkg.py',path,
                    '-o',directory/'link_width_pkg.svh'],check=True)
    cases=[label]
    def vector(case):
        out=directory/case
        out.mkdir(exist_ok=True)
        env=dict(os.environ,TOP_CASE=case,TOP_CASE_DIR=str(out),TOP_WIDTH_TABLE=str(path),
                 TOP_TB=str(reg.TB),TOP_HOST=reg.HOST,EIGHT_ROOT=str(m.ROOT))
        log=out/'matlab.log'
        with log.open('w') as stream:
            slot.run(['matlab','-singleCompThread','-batch',"addpath(getenv('TOP_TB')); export_top"],
                     cwd=out,env=env,stdout=stream,stderr=subprocess.STDOUT,check=True)
        return reg.record(log,'VECTOR',reg.VECTOR_FIELDS)
    with ThreadPoolExecutor(1) as pool:
        builder=pool.submit(reg.build,directory,'verilator',True)
        vectors={case:vector(case) for case in cases}
        sim=builder.result()
    for case,meta in vectors.items():
        row=reg.compare(sim,directory/case,'verilator',meta,False)
        print(row,flush=True)
        m.write_json(directory/(case+'.json'),row)
        assert row['status']=='PASS' and int(row['decoded_bits'])>0


def mapped_area(folder):
    stats=json.loads((folder/'stat.json').read_text())['modules']['\\rx_top']
    assert not stats['num_memories'] and not stats['num_processes']
    macros={}
    for ref,count in stats['num_cells_by_type'].items():
        ref=ref.lstrip('\\')
        if not ref.startswith('sram22_'): continue
        lef=folder/'libs'/(ref+'.lef')
        if not lef.exists():
            source=m.ROOT/'results/link-sram/s2/sta'/lef.name
            shutil.copyfile(source,lef)
        match=re.search(r'\bSIZE\s+([\d.]+)\s+BY\s+([\d.]+)',lef.read_text())
        area=math.prod(map(float,match.groups()))
        macros[ref]=dict(count=count,each=area,area=area*count,lef_sha256=digest(lef))
    assert macros
    sram=sum(row['area'] for row in macros.values())
    report=dict(cells=stats['num_cells'],standard=stats['area'],macros=macros,sram=sram,
                total=stats['area']+sram,delta=stats['area']+sram-698917)
    report['percent']=report['delta']/698917*100
    m.write_json(folder/'area.json',report)
    print(report,flush=True)


def check_widths(folder,path):
    rtl=folder/'rtl'
    xml=folder/'widths.xml'
    subprocess.run(['verilator','--xml-only','--xml-output',xml,'--Mdir',folder/'xml-obj',
                    '--top-module','rx_top','-DLINK_SRAM22','-Wno-fatal',f"-I{folder/'smoke'}",
                    f'-I{rtl}',*sorted(rtl.glob('*.sv'))],check=True)
    tree=ET.parse(xml)
    modules={v.get('name'):v for v in tree.iter('module')}
    quantisers=trace(json.loads(path.read_text()))['quantisers']
    matches={}
    for cell in tree.iter('cell'):
        name=cell.get('submodname')
        if not name.startswith('fx_quant_'):
            continue
        def param(key):
            val=modules[name].find(f"var[@name='{key}']/const").get('name')
            return int(val.split('h')[-1],16)
        cfg=dict(width=param('RAW_W'),right_shift=param('IN_F')-param('OUT_F'),
                 source=[param('IN_W'),param('IN_F')],dest=[param('OUT_W'),param('OUT_F')])
        assert cfg in quantisers.values(),(cell.get('hier'),cfg)
        matches[cell.get('hier')]=cfg
    assert all(q in matches.values() for q in quantisers.values())
    m.write_json(folder/'quantisers.json',matches)
    print(len(matches),'quantisers verified',flush=True)


def synthesize(folder,path):
    sta=module(STA/'run.py')
    sta.WIDTHS=path
    target=folder/'synth'
    # Stop after the timing mapping, before the baseline-only STA pin audit.
    class MappingDone(Exception):
        pass
    def stop(*args):
        raise MappingDone
    sta.run_corner=stop
    sys.argv=['run.py','--mapping','timing','--rtl-dir',str(folder/'rtl'),'--output',str(target),
              '--lib-dir',str(m.ROOT/'results/link-timing/s2/libs'),'--ss-only']
    try:
        sta.main()
    except MappingDone:
        mapped_area(target)


if __name__=='__main__':
    resource.setrlimit(resource.RLIMIT_CORE,(0,0))
    action,which=sys.argv[1:3]
    path=validate()[which]
    folder=HW/which
    if action=='prepare':
        snapshot(folder,json.loads(path.read_text()))
    elif action=='smoke':
        smoke(folder,path,sys.argv[3] if len(sys.argv)>3 else 'awgn_9600_2_2')
    elif action=='synth':
        synthesize(folder,path)
    elif action=='widths':
        check_widths(folder,path)
