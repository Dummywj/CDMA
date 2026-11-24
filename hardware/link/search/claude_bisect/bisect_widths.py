#!/usr/bin/env python3
"""Coordinate-wise bisection width search.

Minimises the sky130 structural area model subject to the theory noise model
predicting < budget dB loss in all three scenarios, feasible, and no
out-of-validated-range warnings. Starts from wide_f1 and sweeps nodes in
descending-area order: bisect fraction bits F (W shrinks with F), then
integer bits I, then the Viterbi scalars. Repeats until no change.

Usage: python3 hardware/link/scripts/bisect_widths.py [--budget 0.35] [--out PATH]
"""
import argparse
import copy
import json
import sys
import tempfile
from pathlib import Path

LINK = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(LINK / "noise"))
sys.path.insert(0, str(LINK / "cost"))
from link_noise_model import evaluate_noise_model  # noqa: E402
from link_structural_cost import estimate_structural_area  # noqa: E402

PARAMS = json.loads((LINK / "noise" / "noise_model_params.json").read_text())
NODE_RANGES = PARAMS["validated_node_ranges"]
SCALAR_RANGES = PARAMS["validated_scalar_ranges"]
# Nodes that must share one binary point (hardware_mismatch otherwise).
GROUPS = [("agc.acc", "agc.threshLo", "agc.threshHi")]


def area(cfg):
    with tempfile.NamedTemporaryFile("w", suffix=".json", delete=False) as fh:
        json.dump(cfg, fh)
    try:
        return estimate_structural_area(fh.name, include_sensitivity=False)["total_area"]
    finally:
        Path(fh.name).unlink()


def ok(cfg, budget):
    r = evaluate_noise_model(copy.deepcopy(cfg))
    if not r["feasible"] or r["warnings"]:
        return False
    return all(s["total_loss_db"] < budget for s in r["scenarios"].values())


def bisect_min(lo, hi, accept):
    """Smallest v in [lo, hi] with accept(v), assuming monotone; hi must pass."""
    while lo < hi:
        mid = (lo + hi) // 2
        if accept(mid):
            hi = mid
        else:
            lo = mid + 1
    return hi


def node_lower(name, key):
    rng = NODE_RANGES.get(name, {}).get(key)
    return rng[0] if rng else (0 if key == "I" else 0)


def search(budget, log, order_mode="descending", start=None, frozen=()):
    cfg = copy.deepcopy(start) if start else json.loads((LINK / "widths" / "wide_f1.json").read_text())
    cfg["name"] = "bisect_s12"
    cfg["description"] = f"Bisection width search, all scenarios < {budget} dB"
    assert ok(cfg, budget), "baseline infeasible"
    per_node = estimate_structural_area(str(LINK / "widths" / "wide_f1.json"),
                                        include_sensitivity=False)["per_node"]
    grouped = {n for g in GROUPS for n in g}
    units = [tuple(g) for g in GROUPS] + [(n,) for n in cfg["nodes"] if n not in grouped]

    def unit_area(u):
        return sum(per_node.get(n, {}).get("total_area", 0) for n in u)
    order = sorted(units, key=lambda u: -unit_area(u))
    if order_mode == "ascending":
        order = order[::-1]
    elif order_mode.startswith("shuffle"):
        import random
        random.Random(int(order_mode[7:] or 0)).shuffle(order)
    for sweep in range(4):
        changed = False
        for unit in order:
            if any(n in frozen for n in unit):
                continue
            before = {n: list(cfg["nodes"][n]) for n in unit}
            ints = {n: before[n][0] - before[n][1] - 1 for n in unit}
            f0 = before[unit[0]][1]

            def with_f(f):
                c = copy.deepcopy(cfg)
                for n in unit:
                    c["nodes"][n] = [ints[n] + f + 1, f]
                return c
            f_lo = max(max(node_lower(n, "F") for n in unit), 0)
            f = bisect_min(min(f_lo, f0), f0, lambda v: ok(with_f(v), budget))
            for n in unit:
                cfg["nodes"][n] = [ints[n] + f + 1, f]
            for n in unit:
                i0 = ints[n]

                def with_i(i, n=n):
                    c = copy.deepcopy(cfg)
                    c["nodes"][n] = [i + f + 1, f]
                    return c
                i_lo = min(max(node_lower(n, "I"), node_lower(n, "W") - f - 1), i0)
                i = bisect_min(i_lo, i0, lambda v: ok(with_i(v), budget))
                cfg["nodes"][n] = [i + f + 1, f]
            for n in unit:
                if cfg["nodes"][n] != before[n]:
                    changed = True
                    log(f"sweep{sweep} {n}: {before[n]} -> {cfg['nodes'][n]}")
        for k in ("depth", "metricWidth", "branchWidth", "q"):
            v0 = cfg["vit"][k]
            lo = SCALAR_RANGES.get(f"vit.{k}", [1, v0])[0]

            def acc(v, k=k):
                c = copy.deepcopy(cfg)
                c["vit"][k] = v
                if k == "q":  # keep the soft-decision shift aligned with q
                    c["vit"]["shift"] = max(SCALAR_RANGES["vit.shift"][0],
                                            cfg["vit"]["shift"] - (v0 - v))
                return ok(c, budget)
            v = bisect_min(int(lo), v0, acc)
            if v != v0:
                if k == "q":
                    cfg["vit"]["shift"] = max(SCALAR_RANGES["vit.shift"][0],
                                              cfg["vit"]["shift"] - (v0 - v))
                cfg["vit"][k] = v
                changed = True
                log(f"sweep{sweep} vit.{k}: {v0} -> {v}")
        if not changed:
            break
    return cfg

def refine(cfg, budget, log, rounds=4):
    """Swap refinement: widen one node by a bit, re-shrink the rest, keep if area drops."""
    best, best_a = cfg, area(cfg)
    for r in range(rounds):
        improved = False
        for n in list(best["nodes"]):
            for bump in ("F", "I"):
                c = copy.deepcopy(best)
                W, F = c["nodes"][n]
                c["nodes"][n] = [W + 1, F + 1] if bump == "F" else [W + 1, F]
                if not ok(c, budget):
                    continue
                grp = next((g for g in GROUPS if n in g), (n,))
                c2 = search(budget, lambda s: None, start=c, frozen=set(grp))
                c2 = search(budget, lambda s: None, start=c2)
                a2 = area(c2)
                if a2 < best_a - 1e-6 and ok(c2, budget):
                    log(f"refine{r} +{bump} {n}: {best_a:.0f} -> {a2:.0f}")
                    best, best_a, improved = c2, a2, True
        if not improved:
            break
    return best


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--budget", type=float, default=0.35)
    ap.add_argument("--order", default="descending", help="descending, ascending or shuffleN")
    ap.add_argument("--refine", action="store_true")
    ap.add_argument("--start", type=Path, default=None)
    ap.add_argument("--out", type=Path, default=LINK / "widths" / "bisect_s12.json")
    a = ap.parse_args()
    log = lambda s: print(s, flush=True)
    start = json.loads(a.start.read_text()) if a.start else None
    cfg = search(a.budget, log, a.order, start=start)
    if a.refine:
        cfg = refine(cfg, a.budget, log)
    a.out.write_text(json.dumps(cfg, indent=2) + "\n")
    r = evaluate_noise_model(copy.deepcopy(cfg))
    print("area", area(cfg), "max_loss_db", r["max_loss_db"],
          {k: s["total_loss_db"] for k, s in r["scenarios"].items()})


if __name__ == "__main__":
    main()
