#!/usr/bin/env python3
"""Joint search over the Viterbi parameters (q, shift, branchWidth, metricWidth, depth).

Coordinate-wise bisection can stall on coupled vit fields. This sweeps every
(q, shift) pair in the validated range, sets branchWidth = q + 1 (the
structural minimum), tries metricWidth from its bound upwards, and bisects depth
in [32, 192] (loss only falls as depth grows). Uses the same feasibility test
and area model as bisect_search. Nodes stay fixed.
"""
import argparse
import copy
import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import bisect_search as bs  # noqa: E402

RANGES = dict(q=(3, 13), shift=(5, 12), metricWidth=(4, 20), depth=(32, 192))


def with_vit(t, **kw):
    c = copy.deepcopy(t)
    c["vit"].update(kw)
    return c


def min_depth(t, budget):
    lo, hi = RANGES["depth"]
    if not bs.ok(with_vit(t, depth=hi), budget):
        return None
    while lo < hi:
        mid = (lo + hi) // 2
        if bs.ok(with_vit(t, depth=mid), budget):
            hi = mid
        else:
            lo = mid + 1
    return lo


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("table", type=Path)
    ap.add_argument("--budget", type=float, default=0.4)
    ap.add_argument("--margin", type=float, default=0.05)
    ap.add_argument("--output", type=Path, required=True)
    a = ap.parse_args()
    budget = a.budget - a.margin
    base = json.loads(a.table.read_text())
    assert bs.ok(base, budget), "baseline violates budget"
    best, best_area = base, bs.area(base)
    print(f"baseline vit={base['vit']} area={best_area:.1f}", flush=True)
    log = []
    for q in range(RANGES["q"][0], RANGES["q"][1] + 1):
        for sh in range(RANGES["shift"][0], RANGES["shift"][1] + 1):
            for mw in range(RANGES["metricWidth"][0], RANGES["metricWidth"][1] + 1):
                t = with_vit(base, q=q, shift=sh, branchWidth=q + 1, metricWidth=mw)
                d = min_depth(t, budget)
                if d is None:
                    continue
                t = with_vit(t, depth=d)
                ar = bs.area(t)
                log.append(dict(q=q, shift=sh, metricWidth=mw, depth=d, area=ar))
                print(f"q={q} sh={sh} mw={mw} depth={d} area={ar:.1f}", flush=True)
                if ar < best_area:
                    best, best_area = t, ar
                break  # smallest feasible mw; wider only adds area
    best = copy.deepcopy(best)
    best["name"] = "vit-joint"
    best["description"] = "Joint vit sweep on top of bisect result"
    a.output.parent.mkdir(parents=True, exist_ok=True)
    a.output.write_text(json.dumps(best, indent=2) + "\n")
    (a.output.parent / "sweep_log.json").write_text(json.dumps(log, indent=1))
    print(f"BEST vit={best['vit']} area={best_area:.1f}")


if __name__ == "__main__":
    main()
