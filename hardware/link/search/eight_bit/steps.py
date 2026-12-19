"""Preflight power recovery on non-acceptance seeds."""
from refine import *
from build import generate


def rebuild():
    generate()
    sync([MODEL/'eight_mex.cpp',MODEL/'eight_ref_agc.m',HERE/'eight_energy.m'])
    cmd="cd('results/link-8bit/model');mex('-R2018a','CXXFLAGS=$CXXFLAGS -std=c++17 -O3 -march=native -ffp-contract=off','eight_mex.cpp')"
    ssh(f'nice -n 10 matlab -singleCompThread -batch {shlex.quote(cmd)}')


def options():
    base=read('tables/compact_2_1.25_v4_8_40')
    group={}
    for mode in (2,3,4):
        for p in [1.05,1.15,1.2,1.25,1.3,1.35,1.4,1.45,1.5]:
            y={**agc(mode,p),'agc.sq':[6,1+int(mode==4)]}
            group[f'gate_{mode}_{p}']=configure(base,**y)
    for f,powers in [(2,[.09,.1,.11]),(3,[.068,.078,.085,.09]),(4,[.017,.022,.031,.075,.085])]:
        for p in powers:
            a=configure(base,**detector(f,p))
            a['experiment'].pop('agcMode')
            group[f'limited_{f}_{p}']=a
    for p in [1.15,1.25,1.35]:
        group[f'sample_{p}']=configure(base,**agc(1,p))
    return group


def test(result):
    ok=True
    report={}
    for ch,d in result.items():
        a,b=d['candidate'],d['wide']
        e=np.array(a['settled_gain_db'])-a['baseline_gain_db']+np.array(a['transition_power_db'])
        t=np.array(a['settling_ms'])-np.array(b['settling_ms'])
        passed=a['locked_frames']==a['frames'] and max(abs(e))<=1 and max(t)<=5
        ok &= bool(passed)
        report[ch]=dict(passed=bool(passed),max_error_db=float(max(abs(e))),max_extra_ms=float(max(t)),gain=a['baseline_gain_db'],lock=a['locked_frames'])
    return dict(passed=ok,channels=report)


def power(label,cfgs,seed=21178100):
    folder=OUT/label
    paths={name:save(name,cfg) for name,cfg in cfgs.items()}
    step=MODEL/'trial_step.m'
    source=(MODEL/'race_step.m').read_text().replace('function race_step(', 'function trial_step(')
    step.write_text(source.replace('20278100',str(seed)).replace('20278200',str(seed+100)))
    sync([step,*paths.values()])
    files={name:folder/(name+'.json') for name in paths}
    todo=[k for k,p in files.items() if not p.exists()]
    result={}
    for i in range(0,len(todo),8):
        batch=todo[i:i+8]
        commands={k:f"trial_step('{rel(paths[k])}','{rel(files[k])}')" for k in batch}
        matlab_calls(label,commands)
        sync([files[k] for k in batch],m.ROOT)
        print(batch,time.ctime(),flush=True)
    for name,path in files.items():
        result[name]=test(json.loads(path.read_text()))
        print(name,result[name]['passed'],*[round(row['max_extra_ms'],2) for row in result[name]['channels'].values()])
    m.write_json(folder/'summary.json',dict(seed=seed,results=result))
    return result


if __name__=='__main__':
    if 'build' in sys.argv:
        rebuild()
    if 'sweep' in sys.argv:
        power('step1',options())
    if 'repeat' in sys.argv:
        group=options()
        top={k:group[k] for k,d in read('step1/summary')['results'].items() if d['passed']}
        if top:
            power('step2',top,22388100)
