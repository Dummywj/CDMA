#!/usr/bin/env python3
"""Coordinate-wise bisection width search.

Minimises the sky130 structural area model subject to the noise model:
every scenario feasible and total loss < budget (default 0.4 dB minus margin).
Variables: integer bits and fraction bits of every node, plus integer
fields of the ``vit`` section. Variables are visited in order of area
saving; each is bisected to the smallest value keeping the table valid.
"""
import argparse, copy, json, sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent / "noise"))
sys.path.insert(0, str(HERE.parent / "cost"))
import link_noise_model as noise  # noqa: E402
import link_structural_cost as cost  # noqa: E402


def area(t):
    return cost.estimate_structural_area(t, include_sensitivity=False)["total_area"]


def ok(t, budget):
    r = noise.evaluate_noise_model(t)
    if not r.get("feasible"):
        return False
    return all(s["feasible"] and s["total_loss_db"] < budget
               for s in r["scenarios"].values())


def variables(t):
    out = []
    for n in t["nodes"]:
        out += [("I", n), ("F", n)]
    for k, v in t.get("vit", {}).items():
        if isinstance(v, int) and not isinstance(v, bool) and v > 1:
            out.append(("vit", k))
    return out


def get(t, var):
    kind, k = var
    if kind == "vit":
        return t["vit"][k]
    w, f = t["nodes"][k]
    return w - f if kind == "I" else f


def put(t, var, val):
    t = copy.deepcopy(t)
    kind, k = var
    if kind == "vit":
        t["vit"][k] = val
        return t
    w, f = t["nodes"][k]
    i = w - f
    if kind == "I":
        i = val
    else:
        f = val
    if i + f < 1:
        raise ValueError("width below 1")
    t["nodes"][k] = [i + f, f]
    return t


_RANGES = json.loads((HERE.parent / "noise" / "noise_model_params.json").read_text()
                     )["validated_node_ranges"]
DEFAULT_I_MIN = -4  # real integer bits (W - F - 1) floor for nodes without a validated range


def lower(var):
    kind, k = var
    if kind == "vit":
        return 1
    if kind == "I":
        # search variable is w - f = real I + 1; allow negative real I (F >= W)
        rr = _RANGES.get(k)
        real_min = rr["I"][0] if rr else DEFAULT_I_MIN
        return real_min + 1
    return 0


def bisect_var(t, var, budget):
    hi = get(t, var)          # known good
    lo = lower(var) - 1       # treated as bad
    while hi - lo > 1:
        mid = (lo + hi) // 2
        cand = put(t, var, mid)
        try:
            good = ok(cand, budget)
        except Exception:
            good = False
        if good:
            hi = mid
        else:
            lo = mid
    return put(t, var, hi)


def order(t):
    base = area(t)
    gain = []
    for var in variables(t):
        v = get(t, var)
        if v <= lower(var):
            continue
        try:
            g = base - area(put(t, var, lower(var)))
        except Exception:
            g = 0.0
        gain.append((g, var))
    gain.sort(key=lambda x: -x[0])
    return [v for _, v in gain]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("table", type=Path)
    ap.add_argument("--budget", type=float, default=0.4)
    ap.add_argument("--margin", type=float, default=0.05)
    ap.add_argument("--passes", type=int, default=3)
    ap.add_argument("--output", type=Path, required=True)
    a = ap.parse_args()
    t = json.loads(a.table.read_text())
    t["name"] = "bisect"
    t["description"] = "Coordinate-wise bisection search result"
    budget = a.budget - a.margin
    assert ok(t, budget), "baseline violates budget"
    for p in range(a.passes):
        before = area(t)
        for var in order(t):
            t = bisect_var(t, var, budget)
        after = area(t)
        print(f"pass {p}: area {before:.0f} -> {after:.0f}", flush=True)
        if after >= before:
            break
    r = noise.evaluate_noise_model(t)
    print(json.dumps({k: v["total_loss_db"] for k, v in r["scenarios"].items()}))
    a.output.parent.mkdir(parents=True, exist_ok=True)
    a.output.write_text(json.dumps(t, indent=2) + "\n")


if __name__ == "__main__":
    main()
