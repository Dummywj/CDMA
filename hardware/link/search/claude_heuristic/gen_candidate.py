#!/usr/bin/env python3
"""Generate an aggressive candidate width table from measured ranges.
Usage: gen_candidate.py <frac_bits> <out.json> [guard=1]
Integer bits include sign; nodes without range data are derived from neighbours."""
import json, math, sys
from pathlib import Path

root = Path(__file__).resolve().parents[4]
base = json.loads((root / 'hardware/link/widths/wide_f1.json').read_text())
rng = json.loads((root / 'results/claude_heuristic/ranges/ranges_agg.json').read_text())
F = int(sys.argv[1]); out = Path(sys.argv[2]); G = int(sys.argv[3]) if len(sys.argv) > 3 else 1

def ib(name):
    m = rng[name]['max']
    return max(1, math.floor(math.log2(m)) + 2) if m > 0 else 1

I = {k: ib(k) for k in base['nodes'] if k in rng}
derived = {
    'agc.detector': I['adc.out'],
    'agc.threshLo': I['agc.acc'], 'agc.threshHi': I['agc.acc'],
    'mf.input': I['mf.out'], 'search.input': I['mf.out'], 'finger.input': I['mf.out'],
    'mf.product': I['mf.out'] + 2, 'mf.acc': I['mf.out'] + 2,
    'search.despread': I['finger.despread'],
    'search.sq': 3,
    'search.iirDiff': I['search.instEnergy'] + 1, 'search.iirStep': I['search.instEnergy'] + 1,
    'pilot.shift': I['pilot.acc'], 'rake.shift': I['rake.acc'],
    'rake.repAcc': I['rake.soft'] + 2,
}
I.update(derived)
nodes = {}
for k, (w0, f0) in base['nodes'].items():
    if k.endswith('scaleCoef') or k == 'mf.coef':
        nodes[k] = [2 + F, F]          # coefficients: s(2,F)
    else:
        i = I[k] + G
        nodes[k] = [i + F, F]
cand = dict(base, name=out.stem, description=f'heuristic candidate F={F} guard={G}', nodes=nodes)
out.parent.mkdir(parents=True, exist_ok=True)
out.write_text(json.dumps(cand, indent=2) + '\n')
print(out, sum(w for w, _ in nodes.values()), 'total bits')
