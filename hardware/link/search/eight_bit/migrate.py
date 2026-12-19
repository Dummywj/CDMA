"""Move missing records from interrupted local batches without changing caches."""
from dispatch import *
from paired import confirm


def pending(bank):
    jobs={}
    for p in (OUT/'schedules').glob('*.json'):
        data=json.loads(p.read_text())
        if f'/{bank}/9600/' in data[0]['output']:
            for x in data:
                if not Path(x['output']).exists():
                    jobs[x['output']]=x
    return list(jobs.values())


def transfer():
    for bank in [57,52]:
        jobs=pending(bank)
        if jobs:
            sync([x['soft_cache'] for x in jobs if Path(x['soft_cache']).exists()])
            print(bank,len(jobs),time.ctime(),flush=True)
            use_server(f'resume-{bank}')
            m.evaluate(jobs,8)
        if bank==57:
            use_server('finish-tune')
            evaluate_family(family(),'tune',57,8,[36,40,64,192])


if __name__=='__main__':
    if len(sys.argv)>1:
        use_server('finish-e1')
        confirm()
    else:
        transfer()
