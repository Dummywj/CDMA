#!/usr/bin/env python3
"""Merge runtime histograms and derive both engineering width tables."""
import argparse
import csv
import json
import math
from pathlib import Path
import runpy

import numpy as np

OUT = Path("results/link-search/heuristic")
WIDE = Path("hardware/link/widths/wide_f1.json")
WIDTH_DIR = WIDE.parent / "heuristic"
TABLE = json.loads(WIDE.read_text())
NODES = tuple(TABLE["nodes"])
FIR = runpy.run_path(str(WIDE.parent.parent / "scripts/gen_width_pkg.py"))
SCENARIOS = {"awgn": 1, "qs_integer": 4, "qs_half": 4, "awgn_4800": 1, "awgn_2400": 1,
             "qs_integer_4800": 4, "qs_integer_2400": 4, "step_awgn": 1, "step_qs": 1}

# F settings follow the signal/thermal-floor and exact-accumulation rules in the report.
# MAC Fs are derived below from their operand binary points.
NO_SAT_F = (
    6, 6, 12, 12, 12, 12,
    6, 12, None, None, 9,
    9, 9, 9, 13, 15, 15, 15, 15, 15, 15,
    9, 9, 9, 11, 12, 11, 11, 11,
    9, 11, 12, 11, 12, 12, 12, 12,
)
BEST_F = (
    4, 4, 8, 8, 8, 8,
    4, 9, None, None, 6,
    6, 6, 6, 10, 12, 12, 12, 12, 12, 12,
    6, 6, 6, 9, 10, 9, 9, 9,
    6, 9, 10, 8, 10, 10, 10, 9,
)

# Pipeline sample ports may share the narrower upstream range exactly.
# Squeezing these in isolation would count the same clipping more than once.
BEST_SAMPLE_I = {"adc.out": 2, "mf.input": 2, "mf.out": 2, "search.input": 2,
                 "search.despread": 3, "finger.input": 2, "finger.despread": 3}


def combine(paths):
    moments = [np.loadtxt(p, delimiter=",") for p in paths]
    hist = sum(np.loadtxt(str(p).replace("_moments.csv", "_hist.csv"), delimiter=",") for p in paths)
    count = hist.sum(1)
    maximum = np.max([x[:, 0] for x in moments], axis=0)
    rms = np.sqrt(sum(x[:, 1] for x in moments) / np.maximum(count, 1))
    return maximum, rms, count, hist


def percentile(bins, count, p, actual_max):
    if not count:
        return float("nan")
    i = int(np.searchsorted(np.cumsum(bins), math.ceil(count * p)))
    if i == 0:
        return 0.0
    # Report the upper edge of a 1/64-mantissa bucket.
    return min(actual_max, math.ldexp(1 + ((i-1) % 64 + 1)/64, (i-1)//64 - 52))


def collect(allow_partial):
    files = []
    groups = {}
    for scenario, shards in SCENARIOS.items():
        paths = [OUT / f"ranges_{scenario}_wide_f1_{i:03d}_moments.csv" for i in range(1, shards+1)]
        paths = [p for p in paths if p.exists()] if allow_partial else paths
        if paths:
            groups[scenario] = combine(paths)
            files.extend(paths)
    groups["all"] = combine(files)
    with (OUT / "ranges.csv").open("w") as handle:
        writer = csv.writer(handle)
        writer.writerow(("scenario", "node", "count", "max", "p99.99", "p99.9", "p99", "p95", "rms"))
        for name, (maximum, rms, count, hist) in groups.items():
            for i, node in enumerate(NODES + ("vit.soft",)):
                row = [percentile(hist[i], count[i], p, maximum[i]) for p in (.9999, .999, .99, .95)]
                writer.writerow([name, node, int(count[i]), maximum[i], *row, rms[i]])
    return dict(zip(NODES, groups["all"][0]))


def integer_bits(value, frac):
    # Positive rail is lower by one LSB than the negative rail.
    return math.ceil(math.log2(value + math.ldexp(1, -frac)))


def derive(name, maximum, fractions, squeeze):
    frac = dict(zip(NODES, fractions, strict=True))
    frac["mf.product"] = frac["mf.acc"] = frac["mf.input"] + frac["mf.coef"]
    integer = {node: integer_bits(maximum[node], frac[node]) for node in NODES}
    if squeeze:
        integer.update(BEST_SAMPLE_I)
        integer["rake.soft"] = min(integer["rake.soft"], -2)
    # Exact FIR product and bound for all possible inputs after ADC/MF input saturation.
    tap_f = frac["mf.coef"]
    taps = np.array([FIR["fx_quant_signed_int"](t, 1+integer["mf.coef"]+tap_f, tap_f)
                     for t in FIR["compute_is95_taps"]()]) * 2.0**-tap_f
    adc_bound = 2.0**integer["mf.input"]
    product_bound = adc_bound * max(abs(taps))
    mac_bound = adc_bound * sum(abs(taps))
    for node, bound in (("mf.product", product_bound), ("mf.acc", mac_bound)):
        required = bound if squeeze else max(maximum[node], bound)
        integer[node] = integer_bits(required, frac[node])

    # Keep the moving sum exact even if all 127 inputs hit their maximum.
    integer["pilot.maAcc"] = max(integer["pilot.maAcc"], integer["pilot.sym"] + 7)
    # Allow unseen channel draws and changed upstream rounding near exact powers of two.
    for node, guard in {"agc.acc": 14, "search.cohAcc": 11, "search.cohScaled": 1,
                        "search.sq": 2, "search.instEnergy": 6, "search.iirDiff": 6,
                        "search.iirStep": 4, "search.avgEnergy": 6, "search.floorSum": 4,
                        "pilot.acc": 8, "pilot.shift": 2, "rake.acc": 7, "rake.shift": 1}.items():
        integer[node] = max(integer[node], guard)

    q, shift, depth = (7, 9, 64) if squeeze else (13, 11, 96)
    # K-1 transitions to connect any state, plus the next branch on a rate-1/2 code.
    metric = (18 * (2**q - 1)).bit_length()
    nodes = {k: [max(2, integer[k] + frac[k] + 1), frac[k]] for k in NODES}
    return dict(name=name,
                description=("Runtime range and local SQNR with controlled datapath clipping" if squeeze
                             else "Measured maxima and conservative local quantization noise margins"),
                agc=TABLE["agc"], vit=dict(q=q, scale=1, shift=shift, branchWidth=q+1,
                                          metricWidth=metric, depth=depth, normalization="minimum"),
                nodes=nodes)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--partial", action="store_true", help="Use completed shards for provisional tables")
    args = parser.parse_args()
    maximum = collect(args.partial)
    WIDTH_DIR.mkdir(parents=True, exist_ok=True)
    for name, fractions, squeeze in (("heuristic_nosat", NO_SAT_F, False), ("heuristic_best", BEST_F, True)):
        table = derive(name, maximum, fractions, squeeze)
        # Keep each node format on one line for review.
        text = json.dumps(table, indent=2)
        for k, (w, f) in table["nodes"].items():
            text = text.replace(f'"{k}": [\n      {w},\n      {f}\n    ]', f'"{k}": [{w}, {f}]')
        (WIDTH_DIR / f"{name}.json").write_text(text + "\n")


if __name__ == "__main__":
    main()
