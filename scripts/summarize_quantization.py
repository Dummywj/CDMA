#!/usr/bin/env python3
"""Summarize paired stage characterization and batch-bootstrap BER crossings."""
import argparse
import csv
from collections import defaultdict
import json
import math
from pathlib import Path
import numpy as np

STAGES = ['tx', 'adc', 'mf', 'search', 'pilot', 'rake', 'soft']


def write(path, rows):
    if not rows:
        return
    with path.open('w') as stream:
        writer = csv.DictWriter(stream, fieldnames=list(rows[0]), lineterminator='\n')
        writer.writeheader()
        writer.writerows(rows)


def crossing(grid, ber):
    for k in range(len(grid)-1):
        if ber[k] >= .001 and 0 < ber[k+1] <= .001:
            a, b = math.log10(ber[k]), math.log10(ber[k+1])
            if a == b:
                return float(grid[k])
            return float(grid[k] + (grid[k+1]-grid[k])*(-3-a)/(b-a))
    return float('nan')


def stages(base):
    for phase in ['screen', 'refine', 'confirm', 'confirm-low', 'confirm-final', 'confirm-low-final', 'soft-final']:
        points = defaultdict(list)
        for file in (base / phase).glob('task_*.csv'):
            stage = 'soft' if phase == 'soft-final' else STAGES[(int(file.stem.split('_')[1])-1) % 7]
            for row in csv.DictReader(file.open()):
                row = {k: float(v) for k, v in row.items()}
                points[(stage, row['Delay'], row['EbNo'], row['Precision'])].append(row)
        rows = []
        for (stage, delay, snr, precision), samples in sorted(points.items()):
            total = lambda key: sum(s[key] for s in samples)
            ratio = total('QuantError') / total('ReferenceDisturbance')
            rows.append(dict(Stage=stage, Delay=delay, EbNo=snr, Precision=precision,
                             Batches=len(samples), FloatBER=total('FloatErrors')/(768*len(samples)),
                             FixedBER=total('FixedErrors')/(768*len(samples)),
                             SoftErrorRatio=ratio, SoftErrorEquivalent_dB=10*math.log10(1+ratio),
                             DecisionDifferences=total('DecisionDifferences'),
                             Clips=total('Clips'), ArithmeticOverflows=total('ArithmeticOverflows')))
        write(base / f'{phase}-summary.csv', rows)
    return points


def load_tx_energy(path):
    with path.open() as stream:
        rows = sorted(csv.DictReader(stream), key=lambda row: int(row['Batch']))
    if [int(row['Batch']) for row in rows] != list(range(len(rows))):
        raise ValueError('Tx energy batches must be unique and contiguous from zero')
    energy = np.array([[float(row[key]) for key in ('FloatEnergy', 'FixedEnergy')] for row in rows])
    if not energy.size or not np.isfinite(energy).all() or not (energy > 0).all():
        raise ValueError('Tx energy must be finite and positive')
    return energy


def tx_gain_db(energy):
    float_energy, fixed_energy = energy.sum(axis=0)
    return float(10 * math.log10(fixed_energy / float_energy))


def combined(base, phase, expected_batches=None, additional_phases=(), tx_energy_file=None,
             nominal_tx_energy=None):
    groups = defaultdict(list)
    for source_phase in (phase, *additional_phases):
        for file in (base / source_phase).glob('task_*.csv'):
            with file.open() as stream:
                for row in csv.DictReader(stream):
                    r = {k: float(v) for k, v in row.items()}
                    groups[(r['Delay'], r['EbNo'])].append(r)
    if expected_batches is not None:
        if not groups or set(delay for delay, _ in groups) != {7, 7.5}:
            raise ValueError(f'{phase}: expected both C and D channel batches')
        if not additional_phases and {snr for delay, snr in groups if delay == 7} != {snr for delay, snr in groups if delay == 7.5}:
            raise ValueError(f'{phase}: C and D have different Eb/N0 grids')
        for point, samples in groups.items():
            if len(samples) != expected_batches:
                raise ValueError(f'{phase}: {point} has {len(samples)} of {expected_batches} batches')
    rows = []
    for (delay, snr), samples in sorted(groups.items()):
        samples.sort(key=lambda r: r['Batch'])
        assert [s['Batch'] for s in samples] == list(range(len(samples)))
        n = len(samples)
        delta = np.array([s['FixedErrors']-s['FloatErrors'] for s in samples])/768
        total = lambda key: sum(s[key] for s in samples)
        rows.append(dict(Delay=delay, EbNo=snr, Batches=n, Bits=768*n,
                         FloatErrors=total('FloatErrors'), FixedErrors=total('FixedErrors'),
                         FloatBER=total('FloatErrors')/(768*n), FixedBER=total('FixedErrors')/(768*n),
                         PairedBERDelta=float(delta.mean()), PairedSE=float(delta.std(ddof=1)/np.sqrt(n)),
                         DecisionDifferences=total('DecisionDifferences'),
                         Clips=total('Clips'), ArithmeticOverflows=total('ArithmeticOverflows'),
                         FloatLocks=total('FloatLocked'), FixedLocks=total('FixedLocked')))
    write(base / f'{phase}-ber.csv', rows)
    thresholds = []
    tx_energy = load_tx_energy(tx_energy_file) if tx_energy_file is not None else None
    rng = np.random.default_rng(20261110)
    for delay in sorted({k[0] for k in groups}):
        snrs = sorted(k[1] for k in groups if k[0] == delay)
        n = min(len(groups[(delay, s)]) for s in snrs)
        if len(snrs) < 2:
            continue
        counts = np.array([[[r['FloatErrors'], r['FixedErrors']] for r in groups[(delay,s)][:n]]
                           for s in snrs]).transpose(1,0,2)
        ber = counts.mean(axis=0)/768
        a, b = crossing(snrs,ber[:,0]), crossing(snrs,ber[:,1])
        boot = []
        energy_adjusted_boot = []
        if tx_energy is not None and len(tx_energy) < n:
            raise ValueError(f'{phase}: Tx energy covers {len(tx_energy)} of {n} batches')
        for _ in range(3000):
            # Resample the same batch indices across SNRs and both models,
            # retaining common transmitted bits and within-batch error bursts.
            indices = rng.integers(n, size=n)
            sample = counts[indices].mean(axis=0)/768
            diff = crossing(snrs,sample[:,1])-crossing(snrs,sample[:,0])
            if math.isfinite(diff):
                boot.append(diff)
                if tx_energy is not None:
                    energy_adjusted_boot.append(diff + tx_gain_db(tx_energy[indices]))
        lo, hi = np.quantile(boot,[.025,.975]) if boot else [math.nan,math.nan]
        threshold = dict(Delay=delay, BatchesPerPoint=n, FloatThreshold_dB=a, FixedThreshold_dB=b,
                         Loss_dB=b-a, Loss95Low_dB=float(lo), Loss95High_dB=float(hi),
                         ValidBootstrapReplicates=len(boot))
        if tx_energy is not None:
            gain = tx_gain_db(tx_energy[:n])
            lo, hi = np.quantile(energy_adjusted_boot, [.025, .975]) if energy_adjusted_boot else [math.nan, math.nan]
            threshold.update(FixedVsFloatTxEnergy_dB=gain, ActualEbNoLoss_dB=b-a+gain,
                             ActualEbNoLoss95Low_dB=float(lo), ActualEbNoLoss95High_dB=float(hi))
            if nominal_tx_energy is not None:
                float_offset, fixed_offset = 10 * np.log10(tx_energy[:n].mean(axis=0) / nominal_tx_energy)
                threshold.update(FloatActualEbNoThreshold_dB=a+float(float_offset),
                                 FixedActualEbNoThreshold_dB=b+float(fixed_offset))
        thresholds.append(threshold)
    write(base / f'{phase}-thresholds.csv', thresholds)
    print(json.dumps(dict(phase=phase,completed_batches=sum(len(x) for x in groups.values()),
                          thresholds=thresholds),ensure_ascii=False,indent=2))


def stage_budgets(base):
    groups = defaultdict(list)
    chosen = json.loads((base/'chosen-soft.json').read_text()) if (base/'chosen-soft.json').exists() else None
    for phase in ['confirm-final', 'confirm-low-final', 'soft-final']:
        for file in (base / phase).glob('task_*.csv'):
            stage = 'soft' if phase == 'soft-final' else STAGES[(int(file.stem.split('_')[1])-1) % 7]
            if stage == 'soft' and phase != 'soft-final':
                continue
            if stage == 'soft' and chosen:
                continue
            for row in csv.DictReader(file.open()):
                r = {k: float(v) for k,v in row.items()}
                groups[(stage,r['Delay'],r['EbNo'])].append(r)
    if chosen:
        for file in (base/'soft-range').glob('task_*.csv'):
            for row in csv.DictReader(file.open()):
                r={k:float(v) for k,v in row.items()}
                if (r['Q'],r['Scale'],r['SoftF']) != (chosen['q'],chosen['scale'],chosen['F']):
                    continue
                r.update(DecisionDifferences=0,ArithmeticOverflows=0)
                groups[('soft',r['Delay'],r['EbNo'])].append(r)
    rows = []
    budgets = dict(zip(STAGES,[.04,.06,.04,.03,.04,.03,.06]))
    for stage in STAGES:
        for delay in [7,7.5]:
            snrs = sorted(k[2] for k in groups if k[:2] == (stage,delay))
            if not snrs:
                continue
            samples = [sorted(groups[(stage,delay,s)],key=lambda r:r['Batch']) for s in snrs]
            float_ber = [sum(r['FloatErrors'] for r in a)/(768*len(a)) for a in samples]
            fixed_ber = [sum(r['FixedErrors'] for r in a)/(768*len(a)) for a in samples]
            total = lambda key: sum(r[key] for a in samples for r in a)
            noise = 10*math.log10(1+total('QuantError')/total('ReferenceDisturbance'))
            loss = crossing(snrs,fixed_ber)-crossing(snrs,float_ber)
            rows.append(dict(Stage=stage,Delay=delay,Budget_dB=budgets[stage],
                             Batches=sum(map(len,samples)),SoftErrorEquivalent_dB=noise,
                             IsolatedThresholdLoss_dB=loss,DecisionDifferences=total('DecisionDifferences'),
                             ArithmeticOverflows=total('ArithmeticOverflows')))
    write(base / 'stage-budgets.csv',rows)


def main():
    p = argparse.ArgumentParser()
    p.add_argument('--base',type=Path,default=Path('results/fixed/quantization'))
    p.add_argument('--phase',default='combined')
    p.add_argument('--combined-only', action='store_true')
    p.add_argument('--expected-batches', type=int)
    p.add_argument('--additional-phase', action='append', default=[])
    p.add_argument('--tx-energy', type=Path)
    p.add_argument('--nominal-tx-energy', type=float,
                   help='Tx energy per batch implicit in the nominal channel Eb/N0')
    args = p.parse_args()
    if args.nominal_tx_energy is not None and (
        args.tx_energy is None or not math.isfinite(args.nominal_tx_energy) or args.nominal_tx_energy <= 0
    ):
        p.error('--nominal-tx-energy requires --tx-energy and a positive finite value')
    if not args.combined_only:
        stages(args.base)
        stage_budgets(args.base)
    combined(args.base, args.phase, args.expected_batches, args.additional_phase, args.tx_energy,
             args.nominal_tx_energy)


if __name__ == '__main__':
    main()
