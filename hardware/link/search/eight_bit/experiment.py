"""Run paired measurements without writing to the original search tree."""
import json
import os
from pathlib import Path
import sys
import time
import random
import numpy as np
import fcntl
from contextlib import contextmanager

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent / "bisect_extreme"))
import slot
import measure as m
import verify_ber as v

OUT = m.ROOT / 'results/link-8bit'
slot.SLOTS = OUT / 'slots'
m.OUT = OUT
DEADLINE = None
COUNTS = dict(zip(m.SCENARIOS, (120, 102, 95)))
LIMIT=OUT/'limit'
JOBS=int(LIMIT.read_text()) if LIMIT.exists() else 7


def small_bootstrap(pairs, scenario, simulations=4000):
    # Same draws as measure.py, with a small working set for the shared host.
    groups=m.grouped_rates(pairs,scenario)
    if not groups:
        return None,None
    point=sum(weight*values.mean(axis=0) for weight,values in groups)
    rng=np.random.default_rng(20261123)
    draws=np.zeros((simulations,len(point)))
    for weight,values in groups:
        batch=max(2,min(100,4096//len(values)))
        for start in range(0,simulations,batch):
            k=min(simulations-start,batch)
            idx=rng.integers(0,len(values),size=(k,len(values)))
            draws[start:start+k]+=weight*values[idx].mean(axis=1)
            if simulations>=10000 and start%10==0:
                time.sleep(.0004)
    return point,draws


def small_stats():
    m.point_and_bootstrap=v.point_and_bootstrap=small_bootstrap


@contextmanager
def acquire(deadline=None):
    slot.SLOTS.mkdir(exist_ok=True)
    while deadline is None or time.time()<deadline:
        limit=int(LIMIT.read_text()) if LIMIT.exists() else 7
        assert 1<=limit<=7
        free=int(Path('/proc/meminfo').read_text().split('MemAvailable:')[1].split()[0])
        if free>6*2**20:
            for n in range(limit):
                with (slot.SLOTS/f'{n}.lock').open('a') as lock:
                    try:
                        fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
                    except BlockingIOError:
                        continue
                    yield lock.fileno()
                    return
        time.sleep(.5)
    raise TimeoutError('No free slot by deadline')


slot.acquire_slot=acquire


def historic():
    # Frozen reconstruction of a truncated six-job verification, zero-based ids.
    q = [(s,i) for s in m.SCENARIOS for _ in range(4) for i in range(120)]
    random.Random(812).shuffle(q)
    q = [(s,i) for s,i in q if s!='awgn' and i>=64]
    missed = {item for k,n in enumerate([9,9,7,9,8,6]) for item in q[k::6][-n:]}
    ids = {s:[i for i in range(120) if (s,i) not in missed] for s in m.SCENARIOS}
    assert {s:len(a) for s,a in ids.items()}==COUNTS,missed
    return ids


def formal(table, name, centers):
    t = v.verify(table, 60, dict.fromkeys(COUNTS,120), JOBS, OUT / (name + '-full.json'), .18, 0, 50, float('inf'),
                 centers=dict(zip(m.SCENARIOS, centers)))
    for suffix,ids in [('', {s:list(range(n)) for s,n in COUNTS.items()}),('-historic', historic())]:
        def selected(spec, scenario, bank, count):
            rows=m.read_pairs(spec,scenario,bank,count)
            assert len(rows)==120
            return [rows[i] for i in ids[scenario]]
        v.read_pairs=selected
        try:
            t['shard_ids']=ids
            t['scenarios']={s:v.check(table,s,60,120,c,.18,10000) for s,c in zip(COUNTS,centers)}
            m.write_json(OUT/(name+suffix+'.json'),t)
            print(suffix,[(x['loss_db'],x['ci95_db']) for x in t['scenarios'].values()])
        finally:
            v.read_pairs=m.read_pairs
    return [round(x['loss_db'], 4) for x in t['scenarios'].values()]


if __name__ == '__main__' and sys.argv[1] == 'baseline':
    assert all((slot.OUT / 'fast' / (p + 'parity-passed')).exists() for p in ('', 'search-', 'tx-'))
    assert formal(m.BASE, 'baseline', [.320, .318, .320]) == [.3492, .3200, .3122]
