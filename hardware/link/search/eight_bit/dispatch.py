"""Run disjoint parameter families on the verified second host."""
from remote import *
from concurrent.futures import ThreadPoolExecutor


def extra():
    group={}
    for p in [.026,.035,.045,.055,.065,.085,.11]:
        for detector in [0,4]:
            for wi,sc,en in [(5,6,7),(5,7,7),(1,6,7),(1,7,8),(1,5,7),(5,7,8)]:
                s=search(1024,0,en,sc)
                s.update({'search.input':[wi,0],'agc.detector':[6,detector],
                          'mf.product':6,'search.cohScaled':[8,sc]})
                group[f'extra{p}_{detector}_{wi}_{sc}_{en}']=design(0,p,extra=s)
    return group


local_evaluate=m.evaluate


def use_server(label,slots=8):
    small_stats()
    n=min(slots,int((STAGE/'jobs').read_text()))
    local=int(os.getenv('EIGHT_LOCAL','0'))
    assert 0<=local<=7
    def dispatch(schedule,jobs,batch_size=2,deadline=None):
        todo={x['output']:x for x in schedule if not Path(x['output']).exists()}
        if not todo: return 0
        ordered=sorted(todo.values(),key=lambda x: -int(x['delay']>0))
        def send(items):
            if items:
                run_remote(label,items,min(len({x['soft_cache'] or x['output'] for x in items}),n))
        if local:
            groups={}
            for item in ordered:
                groups.setdefault(item['soft_cache'] or item['output'],[]).append(item)
            here,there=[],[]
            share=1.4*local/(n+1.4*local)
            for i,group in enumerate(groups.values()):
                target=here if int((i+1)*share)>int(i*share) else there
                target.extend(group)
            with ThreadPoolExecutor(1) as pool:
                pending=pool.submit(local_evaluate,here,local,1)
                send(there)
                pending.result()
        else:
            send(ordered)
        assert all(Path(p).exists() for p in todo)
        return len(todo)
    m.evaluate=v.evaluate=robust.evaluate=dispatch


def follow():
    use_server('extra')
    rows=screen('extra',extra(),6,58)
    top=sorted(extra(),key=lambda k:rows[k]['score'])[:5]
    group={name:extra()[name] for name in top}
    group['low_0.045_4_7_0']=low()['low_0.045_4_7_0']
    use_server('extra-depth')
    evaluate_family(group,'extra-depth',58,16,[36,64,192])


if __name__=='__main__':
    follow()
