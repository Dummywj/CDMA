"""Separate cache entries for structural changes and Viterbi replays."""
from screen import *
from build import MODEL
import hashlib
import verify_robustness as robust

_original_key=m.table_key
_original_items=m.items


def suffix(table):
    cfg=table if isinstance(table,dict) else json.loads(Path(table).read_text())
    if 'experiment' not in cfg:
        return ''
    return '-'+hashlib.sha256(json.dumps(cfg['experiment'],sort_keys=True).encode()).hexdigest()[:12]


def key(table):
    return _original_key(table)+suffix(table)


def items(table,*args,**kw):
    batch=_original_items(table,*args,**kw)
    ext=suffix(table)
    if ext:
        for item in batch:
            if item['soft_cache']:
                old=Path(item['soft_cache'])
                new=old.parents[4].with_name(old.parents[4].name+ext)/old.relative_to(old.parents[4])
                new.parent.mkdir(parents=True,exist_ok=True)
                item['soft_cache']=str(new)
    return batch


m.HERE=robust.HERE=MODEL
m.items=v.items=robust.items=items
v.table_key=m.table_key=key


def parity(table, name, mode=0):
    cmd=f"addpath('{HERE}'); eight_parity('{table}',{mode})"
    with (OUT/(name+'-parity.log')).open('w') as log:
        slot.run(['matlab','-singleCompThread','-batch',cmd],deadline=DEADLINE,
                 stdout=log,stderr=log,check=True)


def limits(cfg):
    a=cfg['vit']
    assert len(cfg['nodes'])==37 and max(w for w,f in cfg['nodes'].values())<=8
    assert a['q']+1<=a['branchWidth']<=7 and a['metricWidth']<=7
