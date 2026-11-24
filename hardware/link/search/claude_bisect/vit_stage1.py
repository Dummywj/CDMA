#!/usr/bin/env python3
"""Stage 1: joint Viterbi search over q, shift, branchWidth, metricWidth, depth.

Other nodes stay at the start table. For each (q, shift, depth), branchWidth
starts at q+1 and metricWidth is scanned upward to the first feasible value;
the min-area feasible point is written out as the start for node bisection.
"""
import argparse
import copy
import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from bisect_widths import LINK, SCALAR_RANGES, area, ok  # noqa: E402


def rng(key):
    lo, hi = SCALAR_RANGES[f"vit.{key}"]
    return int(lo), int(hi)


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--budget", type=float, required=True)
    p.add_argument("--start", type=Path, default=LINK / "widths" / "wide_f1.json")
    p.add_argument("--q-max", type=int, default=8)
    p.add_argument("--depths", default="32,48,64,96,128,192")
    p.add_argument("--out", type=Path, required=True)
    p.add_argument("--log", type=Path)
    a = p.parse_args()

    base = json.loads(a.start.read_text())
    (q_lo, q_hi), (s_lo, s_hi) = rng("q"), rng("shift")
    (b_lo, b_hi), (m_lo, m_hi) = rng("branchWidth"), rng("metricWidth")
    d_lo, d_hi = rng("depth")
    depths = [d for d in map(int, a.depths.split(",")) if d_lo <= d <= d_hi]
    rows, best = [], None
    for q in range(q_lo, min(q_hi, a.q_max) + 1):
        for s in range(s_lo, s_hi + 1):
            for d in depths:
                for b in range(max(b_lo, q + 1), b_hi + 1):
                    hit = None
                    for m in range(m_lo, m_hi + 1):
                        cfg = copy.deepcopy(base)
                        cfg["vit"].update(q=q, shift=s, depth=d,
                                          branchWidth=b, metricWidth=m)
                        if ok(cfg, a.budget):
                            hit = (m, cfg)
                            break
                    if hit:
                        m, cfg = hit
                        ar = area(cfg)
                        rows.append(dict(q=q, shift=s, depth=d, branchWidth=b,
                                         metricWidth=m, area=ar))
                        if best is None or ar < best[0]:
                            best = (ar, cfg)
                        break  # wider branch only adds area
    if a.log:
        a.log.write_text(json.dumps(rows, indent=1) + "\n")
    if best is None:
        sys.exit("no feasible Viterbi point")
    ar, cfg = best
    cfg["name"] = "vit_stage1"
    cfg["description"] = f"Stage 1 joint Viterbi search, all scenarios < {a.budget} dB"
    a.out.write_text(json.dumps(cfg, indent=2) + "\n")
    print("feasible", len(rows), "best area", ar, "vit", cfg["vit"])


if __name__ == "__main__":
    main()
