"""Freeze the common search problem from phase-6 formats and stage-1 measurements."""
import csv
import json
import math
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / 'hardware/results/stage1/search_model.json'
BASE = {'tx': 6, 'adc': 2, 'mf': 4, 'search': 3, 'pilot': 4, 'rake': 4, 'soft': 8}
# The five-bit ADC is fixed. The remaining six precision groups use the same
# zero-to-four-bit reduction grid in all algorithms, stopping at F=0.
DROP_MAX = {'tx':4,'adc':0,'mf':4,'search':3,'pilot':4,'rake':4,'soft':4}


def saving_units(stage,d):
    """Estimated removed adder/comparator bits, multiplier bit products, FF/storage bits.

    Count width-sensitive lanes at their physical replication, not at their
    operation rate. Fixed control lanes, frame storage outside the design,
    and shared finger-input conversion do not generate predicted savings.
    """
    if stage in ('tx','mf'):
        # I/Q, 48 FIR taps. Each multiply and each accumulating/clamping
        # lane loses d bits; the first addition folds into the first product.
        return (2*47 + 2*2*48)*d, 2*48*11*d, 2*47*d
    if stage == 'search':
        # Two coherent adders, complex despread, two squares, metric RAM.
        mul = 4*(11*8-(11-d)*(8-d)) + 2*(10**2-(10-d)**2)
        return 12*d, mul, (2 + 2*49)*d
    if stage == 'pilot':
        # Input precision is shared with the Rake. Count only local savings.
        return 4*d, 0, (2+4)*d
    if stage == 'rake':
        # Four real products in the two-finger combiner. Both operands shrink.
        return 8*d, 4*(10*9-(10-d)*(9-d)), 4*d
    if stage == 'soft':
        f=soft_fraction(8-d)
        # Two 256-state banks, two 192-symbol deinterleave banks.
        return (8*5+4)*d, 0, 512*d+384*(8-f)
    return 0,0,0


def soft_fraction(q):
    return 8 if q>=8 else 6 if q>=7 else 4


def build():
    resources=json.loads((OUT.parent/'resources.json').read_text())
    ops=resources['operator_weights']['sky130']
    a,m,r=[ops[name]['area_per_unit'] for name in ('add','mul','reg')]
    baseline=resources['aggregate']['operator_area_estimate']['sky130']+r*resources['aggregate']['resources']['inferred_memory_bits']
    calibration = ROOT/'ai_docs/reports/quantization/stage-budgets.csv'
    noise={stage:{} for stage in BASE}
    for row in csv.DictReader(calibration.open()):
        channel='C' if float(row['Delay'])==7 else 'D'
        noise[row['Stage']][channel]=math.expm1(float(row['SoftErrorEquivalent_dB'])*math.log(10)/10)
    # The soft-stage table measures only soft.out. Account independently for
    # decoder confidence rounding, whose input-referred LSB is 1/scale.
    # Phase-4 channel variance per real despread soft component at 2.5 dB,
    # normalized by channel energy after MRC (the phase-6 soft-error reference).
    channel_energy=1+.6**2
    soft_noise_variance=(128/10**.25)*channel_energy/(2*64)
    table={}
    for stage,f0 in BASE.items():
        table[stage]=[]
        for d in range(DROP_MAX[stage]+1):
            add,mul,storage=saving_units(stage,d)
            f=f0-d
            powers={}
            for case,p0 in noise[stage].items():
                powers[case]=p0*4**d
                if stage=='soft':
                    powers[case]=p0*4**(8-soft_fraction(f))+1/(12*2**(2*(f-3))*soft_noise_variance)
            table[stage].append({'level':f,'drop':d,'saving':a*add+m*mul+r*storage,'noise_ratio':powers})
    return {'budget_db':.40,'budget_ratio':10**(.40/10)-1,'baseline_cost':baseline,
            'objective':'sky130 operator area plus DFF-equivalent inferred memory; external RAM/ROM reported separately',
            'stage_order':list(BASE),'constraints':'Both independent noise-power sums C and D must meet budget_ratio.',
            'options':table,'soft_noise_variance':soft_noise_variance}


if __name__=='__main__':
    OUT.write_text(json.dumps(build(),indent=2)+'\n')
