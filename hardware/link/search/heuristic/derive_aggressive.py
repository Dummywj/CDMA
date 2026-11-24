#!/usr/bin/env python3
"""Derive the Round 2 table and the named engineering ablation profiles."""
import argparse
import json
from pathlib import Path

WIDTHS = Path("hardware/link/widths/heuristic")
SCRATCH = Path("results/link-search/heuristic/profiles")

# Signed formats, grouped by the mechanism that consumes the error budget.
FRONTEND = {
    "adc.out": [6, 4],
    "agc.detector": [6, 4],
    "agc.sq": [10, 6],
    "agc.acc": [20, 6],
    "agc.threshLo": [17, 6],
    "agc.threshHi": [18, 6],
    "mf.input": [6, 4],
    "mf.coef": [9, 8],
    "mf.product": [14, 12],
    "mf.acc": [16, 12],
    "mf.out": [7, 5],
}
SEARCHER = {
    "search.input": [6, 4],
    "search.despread": [7, 4],
    "search.cohAcc": [15, 4],
    "search.cohScaled": [9, 8],
    "search.sq": [11, 8],
    "search.instEnergy": [14, 8],
    "search.iirDiff": [14, 8],
    "search.iirStep": [12, 8],
    "search.avgEnergy": [14, 8],
    "search.floorSum": [13, 8],
}
INITIAL_RAKE = {
    "finger.input": [7, 5],
    "finger.despread": [8, 5],
    "pilot.acc": [14, 5],
    "pilot.shift": [10, 7],
    "pilot.scaleCoef": [8, 8],
    "pilot.sym": [7, 7],
    "pilot.maAcc": [14, 7],
    "pilot.hHat": [8, 8],
    "rake.acc": [13, 5],
    "rake.shift": [10, 8],
    "rake.scaleCoef": [10, 8],
    "rake.sym": [7, 7],
    "rake.weighted": [9, 9],
    "rake.mrc": [9, 9],
    "rake.repAcc": [10, 9],
    "rake.soft": [6, 8],
}
INITIAL_VITERBI = {"q": 5, "shift": 8, "branchWidth": 6, "metricWidth": 9, "depth": 44}
RAKE = INITIAL_RAKE | {"rake.soft": [7, 9]}
VITERBI = {"q": 6, "shift": 9, "branchWidth": 7, "metricWidth": 10, "depth": 48}


def write(directory, name, base, nodes, vit, description):
    table = dict(base, name=name, description=description,
                 nodes=base["nodes"] | nodes, vit=base["vit"] | vit)
    assert table["nodes"].keys() == base["nodes"].keys()
    assert len(table["nodes"]) == 37
    assert all(width >= 2 and frac >= 0 for width, frac in table["nodes"].values())
    assert table["vit"].keys() == base["vit"].keys()
    assert table["vit"]["branchWidth"] >= table["vit"]["q"] + 1
    assert 1 <= table["vit"]["depth"] <= 192
    lines = json.dumps(table, indent=2)
    for node, (width, frac) in table["nodes"].items():
        lines = lines.replace(f'"{node}": [\n      {width},\n      {frac}\n    ]',
                              f'"{node}": [{width}, {frac}]')
    directory.mkdir(parents=True, exist_ok=True)
    (directory / f"{name}.json").write_text(lines + "\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--diagnostics", action="store_true", help="Also generate stage ablations")
    args = parser.parse_args()
    base = json.loads((WIDTHS / "heuristic_best.json").read_text())
    write(WIDTHS, "heuristic_aggressive", base, FRONTEND | SEARCHER | RAKE, VITERBI,
          "Round 2 engineering heuristic for stored state and controlled clipping")
    if args.diagnostics:
        write(SCRATCH, "aggressive_initial", base, FRONTEND | SEARCHER | INITIAL_RAKE, INITIAL_VITERBI,
              "Round 2 initial profile with coarser soft quantization")
        write(SCRATCH, "aggressive_front", base, FRONTEND | SEARCHER, {},
              "Round 2 frontend and Searcher ablation")
        write(SCRATCH, "aggressive_rake", base, INITIAL_RAKE, {},
              "Round 2 Pilot and Rake ablation")
        write(SCRATCH, "aggressive_decoder", base, {}, INITIAL_VITERBI,
              "Round 2 Viterbi ablation")


if __name__ == "__main__":
    main()
