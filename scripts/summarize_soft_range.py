#!/usr/bin/env python3
"""Compare reliability ranges using the same observations and frame decoder."""
import csv
from collections import defaultdict
from pathlib import Path
from summarize_quantization import crossing, write

base=Path('results/fixed/quantization')
groups=defaultdict(list)
for file in (base/'soft-range').glob('task_*.csv'):
    for row in csv.DictReader(file.open()):
        r={k:float(v) for k,v in row.items()}
        groups[(r['Q'],r['Scale'],r['SoftF'],r['Delay'],r['EbNo'])].append(r)
rows=[]
for q,scale,F,delay in sorted({k[:4] for k in groups}):
    snrs=sorted(k[4] for k in groups if k[:4]==(q,scale,F,delay))
    samples=[groups[(q,scale,F,delay,s)] for s in snrs]
    a=[sum(r['FloatErrors'] for r in s)/(768*len(s)) for s in samples]
    b=[sum(r['FixedErrors'] for r in s)/(768*len(s)) for s in samples]
    rows.append(dict(Q=q,Scale=scale,SoftF=F,Delay=delay,Batches=sum(map(len,samples)),
                     HalfRange=(2**q-1)/(2*scale),
                     Loss_dB=crossing(snrs,b)-crossing(snrs,a),
                     FloatErrors=sum(r['FloatErrors'] for s in samples for r in s),
                     FixedErrors=sum(r['FixedErrors'] for s in samples for r in s),
                     Clips=sum(r['Clips'] for s in samples for r in s)))
write(base/'soft-range-summary.csv',rows)
for row in rows:
    print(row)
