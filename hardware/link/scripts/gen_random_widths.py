#!/usr/bin/env python3
"""Generate reproducible random narrow width tables for H1 verification and H2 hold-out.

Produces valid per-node (W, F) tables satisfying MATLAB fx_guard (<2^53) and
vit_decode constraints, including deliberately saturating narrow points, small
ADC/coefficient widths, varied AGC target power, and short Viterbi traceback depths.
"""
import argparse
import json
import random
from pathlib import Path

from gen_width_pkg import generate_svh

# Per-node sampling ranges: (I_min, I_max, F_min, F_max), where W = 1 + I + F
# Ranges span from deliberately tight/saturating to generous-but-narrow.
NODE_RANGES = {
    "adc.out":           (1, 5,  3, 14),
    "agc.detector":      (1, 5,  3, 12),
    "agc.sq":            (4, 10, 2, 12),
    "agc.acc":           (10, 18, 2, 10),
    "mf.input":          (1, 5,  3, 14),
    "mf.coef":           (0, 2,  6, 16),
    "mf.product":        (2, 6,  8, 20),
    "mf.acc":            (3, 8,  8, 20),
    "mf.out":            (1, 5,  4, 14),
    "search.input":      (1, 5,  4, 14),
    "search.despread":   (2, 6,  4, 14),
    "search.cohAcc":     (7, 14, 4, 14),
    "search.cohScaled":  (1, 5,  4, 14),
    "search.sq":         (4, 10, 4, 14),
    "search.instEnergy": (6, 14, 4, 14),
    "search.iirDiff":    (6, 14, 4, 14),
    "search.iirStep":    (6, 14, 4, 14),
    "search.avgEnergy":  (6, 14, 4, 14),
    "search.floorSum":   (8, 16, 4, 14),
    "finger.input":      (1, 5,  4, 14),
    "finger.despread":   (2, 6,  4, 14),
    "pilot.acc":         (5, 11, 4, 14),
    "pilot.shift":       (1, 5,  4, 14),
    "pilot.scaleCoef":   (0, 2,  6, 16),
    "pilot.sym":         (1, 5,  4, 14),
    "pilot.maAcc":       (4, 10, 4, 14),
    "pilot.hHat":        (1, 5,  4, 14),
    "rake.acc":          (5, 11, 4, 14),
    "rake.shift":        (1, 5,  4, 14),
    "rake.scaleCoef":    (1, 3,  6, 16),
    "rake.sym":          (1, 5,  4, 14),
    "rake.weighted":     (1, 5,  4, 14),
    "rake.mrc":          (2, 6,  4, 14),
    "rake.repAcc":       (2, 7,  4, 14),
    "rake.soft":         (1, 5,  4, 14),
}

TB_DEPTHS = [24, 32, 40, 48, 64, 96, 128, 192]
TARGET_POWERS = [0.25, 0.5, 0.75, 1.0, 1.5, 2.0]


def sample_table(rng: random.Random, name: str, force_tight: bool = False) -> dict:
    nodes = {}
    for node, (i_lo, i_hi, f_lo, f_hi) in NODE_RANGES.items():
        if force_tight:
            ib = rng.randint(i_lo, min(i_hi, i_lo + 1))
            fb = rng.randint(f_lo, min(f_hi, f_lo + 4))
        else:
            ib = rng.randint(i_lo, i_hi)
            fb = rng.randint(f_lo, f_hi)
        w = 1 + ib + fb
        nodes[node] = [w, fb]

    # Ensure agc.threshLo and agc.threshHi share F with agc.acc (link_fx_agc_step.m requirement)
    w_acc, f_acc = nodes["agc.acc"]
    nodes["agc.threshLo"] = [w_acc, f_acc]
    nodes["agc.threshHi"] = [w_acc, f_acc]

    # Ensure mf.product / mf.acc stay within MATLAB exact double range (W <= 48)
    for k in ("mf.product", "mf.acc"):
        w, f = nodes[k]
        if w > 48:
            nodes[k] = [48, min(f, 40)]

    # Viterbi parameters
    q = rng.randint(3, 6) if force_tight else rng.randint(3, 12)
    bw = q + rng.randint(1, 3)
    mw = max(bw + 3, rng.randint(bw + 3, min(22, bw + 8)))
    shift = rng.randint(max(2, q - 3), min(12, q + 2))
    depth = rng.choice(TB_DEPTHS[:5] if force_tight else TB_DEPTHS)

    return {
        "name": name,
        "description": "Random narrow width table" + (" (tight/saturating)" if force_tight else ""),
        "agc": {
            "targetPower": rng.choice(TARGET_POWERS),
            "stepDb": 0.5,
            "blockSamples": 1024,
            "minGainDb": -24.0,
            "maxGainDb": 24.0,
        },
        "vit": {
            "q": q,
            "scale": 1,
            "shift": shift,
            "branchWidth": bw,
            "metricWidth": mw,
            "depth": depth,
            "normalization": "minimum",
        },
        "nodes": nodes,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out-dir", type=Path, required=True)
    parser.add_argument("--prefix", default="rand")
    parser.add_argument("--count", type=int, default=25)
    parser.add_argument("--seed", type=int, default=20261120)
    parser.add_argument("--tight-count", type=int, default=6,
                        help="Number of leading tables forced to tight/saturating widths")
    args = parser.parse_args()

    rng = random.Random(args.seed)
    args.out_dir.mkdir(parents=True, exist_ok=True)
    manifest = []
    for idx in range(1, args.count + 1):
        name = f"{args.prefix}_{idx:02d}"
        tbl = sample_table(rng, name, force_tight=(idx <= args.tight_count))
        # Validate SV header generation succeeds cleanly
        _ = generate_svh(tbl)
        p = args.out_dir / f"{name}.json"
        p.write_text(json.dumps(tbl, indent=2) + "\n")
        manifest.append(p.name)

    (args.out_dir / "manifest.json").write_text(json.dumps({
        "prefix": args.prefix,
        "seed": args.seed,
        "count": args.count,
        "tight_count": args.tight_count,
        "files": manifest,
    }, indent=2) + "\n")
    print(f"Generated {args.count} width tables in {args.out_dir}")


if __name__ == "__main__":
    main()
