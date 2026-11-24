#!/usr/bin/env python3
"""claude_free cand_v2 search: per-scenario surrogate budgets.

Runs coordinate bisection (bisect_search, negative I allowed) alternated with
a joint Viterbi sweep (vit_joint_search logic) until area stops decreasing.
Budgets: AWGN <= --awgn, QS scenarios <= --qs (surrogate dB).
"""
import argparse, copy, json, sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
import bisect_search as bs  # noqa: E402
import vit_joint_search as vj  # noqa: E402

LIMITS = {}


def ok(t, _budget=None):
    r = bs.noise.evaluate_noise_model(t)
    if not r.get("feasible"):
        return False
    for name, s in r["scenarios"].items():
        lim = LIMITS["awgn"] if name.startswith("awgn") else LIMITS["qs"]
        if not (s["feasible"] and s["total_loss_db"] <= lim):
            return False
    return True


bs.ok = ok  # vj uses bs.ok too


def vit_sweep(base):
    best, best_area = base, bs.area(base)
    R = vj.RANGES
    for q in range(R["q"][0], R["q"][1] + 1):
        for sh in range(R["shift"][0], R["shift"][1] + 1):
            for mw in range(R["metricWidth"][0], R["metricWidth"][1] + 1):
                t = vj.with_vit(base, q=q, shift=sh, branchWidth=q + 1, metricWidth=mw)
                try:
                    d = vj.min_depth(t, None)
                except Exception:
                    d = None
                if d is None:
                    continue
                t = vj.with_vit(t, depth=d)
                ar = bs.area(t)
                if ar < best_area:
                    best, best_area = t, ar
                break
    return best


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("table", type=Path)
    ap.add_argument("--awgn", type=float, default=0.25)
    ap.add_argument("--qs", type=float, default=0.16)
    ap.add_argument("--rounds", type=int, default=4)
    ap.add_argument("--output", type=Path, required=True)
    a = ap.parse_args()
    LIMITS.update(awgn=a.awgn, qs=a.qs)
    t = json.loads(a.table.read_text())
    assert ok(t), "baseline violates per-scenario budgets"
    for rnd in range(a.rounds):
        before = bs.area(t)
        for var in bs.order(t):
            t = bs.bisect_var(t, var, None)
        t = vit_sweep(t)
        after = bs.area(t)
        print(f"round {rnd}: area {before:.0f} -> {after:.0f} vit={t['vit']}", flush=True)
        if after >= before:
            break
    t = copy.deepcopy(t)
    t["name"] = "cand_v2"
    t["description"] = f"claude_free joint search, AWGN<={a.awgn} QS<={a.qs} surrogate dB"
    r = bs.noise.evaluate_noise_model(t)
    print(json.dumps({k: v["total_loss_db"] for k, v in r["scenarios"].items()}))
    a.output.parent.mkdir(parents=True, exist_ok=True)
    a.output.write_text(json.dumps(t, indent=2) + "\n")


if __name__ == "__main__":
    main()
