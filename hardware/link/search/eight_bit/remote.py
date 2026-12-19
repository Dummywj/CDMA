"""Send only scheduled MATLAB jobs to the second host and collect their outputs."""
from tune import *
import subprocess
import shlex
import struct

os.environ['LC_ALL']='C'
HOST='cherry@192.168.0.100'
DEST=Path('/home/cherry/cdma-link-8bit')
STAGE=OUT/'remote'
REL=OUT.relative_to(m.ROOT)
ENV=f'export LC_ALL=C TMPDIR={DEST}/tmp MATLAB_PREFDIR={DEST}/prefs XDG_CACHE_HOME={DEST}/cache OMP_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 MKL_NUM_THREADS=1; cd {DEST} || exit 1; '


def ssh(cmd,**kw):
    return subprocess.run(['ssh','-o','BatchMode=yes',HOST,ENV+cmd],check=True,text=True,**kw)


def sync(files,target=None):
    args=['rsync','-a','--files-from=-']
    paths=[str(Path(f).relative_to(m.ROOT)) for f in sorted(set(map(str,files)))]
    remote=f'{HOST}:{DEST}/'
    if target:
        target.mkdir(parents=True,exist_ok=True)
        args.extend([remote,str(target)+'/'])
    else:
        args.extend([str(m.ROOT)+'/',remote])
    subprocess.run(args,input='\n'.join(paths)+'\n',text=True,check=True)


def stage(label,jobs,n):
    assert 0<n<=8 and jobs
    folder=STAGE/label
    folder.mkdir(exist_ok=True,parents=True)
    groups={}
    for j in jobs:
        groups.setdefault(j['soft_cache'] or j['output'],[]).append(j)
    chunks=[[] for i in range(n)]
    for i,g in enumerate(groups.values()):
        chunks[i%n]+=g
    files=[x['table'] for x in jobs]
    dirs=set()
    for i,part in enumerate(chunks):
        assert part
        schedule=folder/f'{i}.json'
        m.write_json(schedule,json.loads(json.dumps(part).replace(str(m.ROOT),str(DEST))))
        files.append(schedule)
        for x in part:
            for k in ('output','soft_cache'):
                if x[k]:
                    dirs.add(str(Path(x[k]).parent.relative_to(m.ROOT)))
    (folder/'dirs').write_text('\n'.join(sorted(dirs))+'\n')
    sync(files+[folder/'dirs'])
    m.write_json(folder/'manifest.json',jobs)
    remote=folder.relative_to(m.ROOT)
    ssh(f"xargs -d '\\n' -a {remote}/dirs mkdir -p")
    return remote


def worker(remote,i):
    cmd=f"addpath('results/link-search/bisect_extreme/fast','results/link-8bit/model');race_worker('{remote}/{i}.json')"
    return (f"nice -n 10 matlab -singleCompThread -batch "
            f"{shlex.quote(cmd)} >{remote}/{i}.log 2>&1")


def collect(label,jobs,n,target=m.ROOT):
    logs=[STAGE/label/f'{i}.log' for i in range(n)]
    sync(logs,m.ROOT)
    sync([x[k] for x in jobs for k in ('output','soft_cache') if x[k]],target)


def run_remote(label,jobs,n,target=m.ROOT):
    remote=stage(label,jobs,n)
    cmd='set -e; pids=(); '
    for i in range(n):
        cmd+=worker(remote,i)+' & pids+=($!); sleep .25; '
    cmd+='status=0; for p in "${pids[@]}"; do wait "$p" || status=1; done; exit $status'
    try:
        ssh(cmd)
    finally:
        collect(label,jobs,n,target)


def soft(p):
    data=p.read_bytes()
    i=data.index(b'\x01\x00\x04\x00soft')+8
    dtype,n=struct.unpack_from('<II',data,i)
    assert dtype==9
    return np.frombuffer(data,dtype='<f8',count=n//8,offset=i+8)


def compare():
    root=STAGE/'cross'
    tables=[m.BASE,OUT/'tables/short2_1.0_128_24_3_v5_9_36.json']
    jobs=[x for a in tables for s in m.SCENARIOS for x in m.items(a,s,.32,56,0,4)]
    run_remote('cross-jobs',jobs,8,root)
    report=[]
    for row in jobs:
        local=Path(row['output'])
        copy=root/local.relative_to(m.ROOT)
        a,b=[json.loads(p.read_text()) for p in (local,copy)]
        diff=[k for k in ['errors','bits','stratum','weights','active'] if a[k]!=b[k]]
        path=Path(row['soft_cache'])
        x,y=soft(path),soft(root/path.relative_to(m.ROOT))
        report.append(dict(file=str(local.relative_to(OUT)),different=diff,soft_count=len(x),
                           soft_differences=int(np.count_nonzero(x!=y)),max_diff=float(np.max(np.abs(x-y)))))
    m.write_json(STAGE/'cross.json',report)
    print(len(report),sum(d['soft_count'] for d in report),[d for d in report if d['different'] or d['soft_differences']])


if __name__=='__main__':
    compare()
