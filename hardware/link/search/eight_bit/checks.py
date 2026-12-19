"""Exercise independent low-rate, AGC step, and reference checks on the simulation host."""
from dispatch import *


def rel(path):
    return str(path.relative_to(m.ROOT))


def matlab_calls(label,calls):
    # One isolated stdout log per command, all launched by the same SSH shell.
    folder=OUT/label
    folder.mkdir(parents=True,exist_ok=True)
    assert 1<=len(calls)<=8
    command=f'mkdir -p {rel(folder)}; pids=(); '
    logs=[]
    for name,cmd in calls.items():
        path=folder/(name+'.log')
        logs.append(path)
        batch=f"addpath('{rel(MODEL)}','{rel(HERE)}');{cmd}"
        command+=f'nice -n 10 matlab -singleCompThread -batch {shlex.quote(batch)} >{rel(path)} 2>&1 & pids+=($!); sleep .2; '
    command+='status=0; for p in "${pids[@]}"; do wait "$p" || status=1; done; exit $status'
    try:
        ssh(command)
    finally:
        sync(logs,m.ROOT)


def stress(label,paths,bank,count):
    assert bank!=60 and len(paths)<=8
    use_server(label+'-low')
    sched=[item for a in (m.WIDE,*paths.values()) for rate in (4800,2400)
           for scenario in m.SCENARIOS for item in m.items(a,scenario,0.,bank,0,count,rate)]
    m.evaluate(sched,8)
    folder=OUT/label
    step=MODEL/'race_step.m'
    if bank!=101:
        source=step.read_text().replace('function race_step(', 'function trial_step(')
        step=MODEL/'trial_step.m'
        step.write_text(source.replace('20278100','21178100').replace('20278200','21178200'))
    sync([step,*paths.values()])
    files={name:folder/(name+'.json') for name in paths}
    commands={name:f"{step.stem}('{rel(a)}','{rel(files[name])}')" for name,a in paths.items()}
    matlab_calls(label,commands)
    sync(files.values(),m.ROOT)
    result={}
    for name,table in paths.items():
        robust.power_step=lambda *args:json.loads(files[name].read_text())
        result[name]=robust.verify(table,count,8,bank,folder)
        print(name,result[name]['passed'],flush=True)
    m.write_json(folder/'summary.json',dict(bank=bank,count=count,results=result))
    return result


def reference(label,paths):
    sync([HERE/'eight_parity.m',*paths.values()])
    calls={name:f"eight_parity('{rel(a)}',{2 if suffix(a) else 0})" for name,a in paths.items()}
    matlab_calls(label,calls)
    for name in paths:
        assert (OUT/label/f'{name}.log').read_text().count('PASS ')==4


def read_tables(names):
    return {name:OUT/'tables'/f'{name}.json' for name in names}


def controls():
    # Test each width alone at F=1 as well as the shared-F variants.
    configs={k+'_only':configure(**{k:1}) for k in AGC}
    configs['agc_unsigned']=configure(**{k:[9,0] for k in AGC})
    for k in AGC:
        configs[k+'_F0']=configure(**{key:[8 if key==k else BASE['nodes'][key][0],0] for key in AGC})
    use_server('agc-single')
    screen('agc-single',configs,6,51)


if __name__=='__main__':
    if sys.argv[1]=='controls':
        controls()
    elif sys.argv[1]=='stress':
        stress(sys.argv[2],read_tables(sys.argv[3:]),103,3)
    elif sys.argv[1]=='ref':
        reference(sys.argv[2],read_tables(sys.argv[3:]))
