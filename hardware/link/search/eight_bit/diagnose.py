"""Collect saturation counts and pre-saturation rounding residuals in separate reference runs."""
from checks import *


def probe():
    fixed=m.ROOT/'matlab/fixed'
    diag=OUT/'diagnostic-fixed'
    files=[HERE/'eight_diagnose.m',HERE/'eight_resid.m']
    for path in [*fixed.glob('fx_*.m'),*(fixed/'private').glob('*.m')]:
        dest=diag/path.relative_to(fixed)
        content=path.read_text()
        if path.name=='fx_integer_quant.m':
            content=content.replace('over=v<lo','eight_resid(name,scaled,v,lo,hi);\nover=v<lo')
        elif path.name=='fx_quant.m':
            content=content.replace('over = q < lo','eight_resid(name,scaled,q,lo,hi);\nover = q < lo')
        dest.parent.mkdir(exist_ok=True,parents=True)
        dest.write_text(content)
        files.append(dest)
    label='diagnostic'
    folder=OUT/label
    rows=read('selected')
    commands={str(i):'' for i in range(8)}
    outputs={}
    for i,node in enumerate(['search.cohAcc']+[k for k in NODES if k!='search.cohAcc']):
        path=OUT/'tables'/((node+'_only' if node in AGC else rows[node])+'.json')
        files.append(path)
        outputs[node]=folder/(node+'.json')
        commands[str(i%8)]+=f"eight_diagnose('{rel(path)}','{node}','{rel(outputs[node])}');"
    sync(files)
    matlab_calls(label,commands)
    sync(outputs.values(),m.ROOT)
    summary={k:json.loads(p.read_text()) for k,p in outputs.items()}
    m.write_json(folder/'summary.json',summary)
    for k,row in summary.items():
        print(k,*[(r['saturated'],r['total'],round(r['mean_lsb'],4),round(r['rms_lsb'],4)) for r in row.values()])


if __name__=='__main__':
    probe()
