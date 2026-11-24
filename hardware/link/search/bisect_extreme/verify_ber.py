#!/usr/bin/env python3
"""Measure paired BER=1e-3 crossings on an independent seed bank."""

import argparse
import json
from pathlib import Path
import random
import sys
import time

import numpy as np

from measure import (FINAL, OUT, SCENARIOS, SEARCH_OFFSET, WIDE, evaluate, items,
                     point_and_bootstrap, read_pairs, stats, table_key, write_json)

TARGET = 1e-3
HALF_WIDTH = .04
UPPER_LIMIT = .40


def crossing(x, y):
    with np.errstate(divide="ignore", invalid="ignore"):
        log_ber = np.log(y)
        return x[0] + (x[1] - x[0]) * (np.log(TARGET) - log_ber[..., 0]) / (
            log_ber[..., 1] - log_ber[..., 0])


def offsets(center, span):
    return [round(center - span, 4), round(center + span, 4)]


def center_for(table, scenario, search_bank, search_count):
    score = stats(table, scenario, SEARCH_OFFSET, search_bank, search_count)
    return round(score["loss"], 3) if score and score["loss"] is not None else SEARCH_OFFSET


def check(table, scenario, bank, count, center, span, simulations):
    left = offsets(0., span)
    right = offsets(center, span)
    spec = [(WIDE, x) for x in left] + [(table, x) for x in right]
    pairs = read_pairs(spec, scenario, bank, count)
    if not pairs:
        return {"status": "pending", "shards": 0, "offsets": [left, right]}
    point, samples = point_and_bootstrap(pairs, scenario, simulations)
    bracket = point[0] > TARGET >= point[1] and point[2] > TARGET >= point[3]
    loss = crossing(right, point[2:]) - crossing(left, point[:2])
    samples = (crossing(right, samples[:, 2:]) - crossing(left, samples[:, :2]))
    samples = samples[np.isfinite(samples)]
    common = {
        "shards": len(pairs), "offsets": [left, right], "ber": point.tolist(),
        "brackets": bool(bracket),
    }
    if len(samples) < .99 * simulations or not np.isfinite(loss):
        return {**common, "status": "insufficient"}
    low, high = np.quantile(samples, [.025, .975])
    half_width = max(loss - low, high - loss)
    return {
        **common, "loss_db": float(loss), "ci95_db": [float(low), float(high)],
        "half_width_db": float(half_width),
        "crossings_db": [float(SCENARIOS[scenario][1] + crossing(offset, values))
                         for offset, values in [(left, point[:2]), (right, point[2:])]],
        "status": "pass" if bracket and half_width <= HALF_WIDTH and high < UPPER_LIMIT else "fail",
    }


def verify(table, bank, counts, jobs, output, span, search_bank, search_count,
           until, centers=None, scenarios=tuple(SCENARIOS), stats_only=False):
    if centers is None:
        centers = {scenario: center_for(table, scenario, search_bank, search_count)
                   for scenario in scenarios}
    summary = {"bank": bank, "table": table_key(table), "centers": centers, "scenarios": {}}
    rounds = [counts] if isinstance(counts, dict) else [dict.fromkeys(scenarios, n) for n in counts]
    for n_by_scenario in rounds:
        pending = []
        for scenario in scenarios:
            if summary["scenarios"].get(scenario, {}).get("status") == "pass":
                continue
            spec = [(WIDE, x) for x in offsets(0., span)]
            spec += [(table, x) for x in offsets(centers[scenario], span)]
            pending.extend(item for path, offset in spec for item in
                           items(path, scenario, offset, bank, 0, n_by_scenario[scenario]))
        if not pending or time.time() >= until:
            break
        random.Random(812).shuffle(pending)
        if not stats_only:
            evaluate(pending, jobs, batch_size=2, deadline=until if np.isfinite(until) else None)
        for scenario in scenarios:
            if summary["scenarios"].get(scenario, {}).get("status") != "pass":
                summary["scenarios"][scenario] = check(
                    table, scenario, bank, n_by_scenario[scenario], centers[scenario], span, 10000)
        write_json(output, summary)
        print(json.dumps(summary), flush=True)
    return summary


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("table", nargs="?", type=Path, default=FINAL)
    parser.add_argument("--bank", type=int, default=70)
    parser.add_argument("--counts", nargs="+", default=[30, 45, 65], type=int)
    parser.add_argument("--jobs", default=7, choices=range(1, 8), type=int)
    parser.add_argument("--span", default=.18, type=float)
    parser.add_argument("--center", nargs=3, type=float)
    parser.add_argument("--search-bank", default=0, type=int)
    parser.add_argument("--search-count", default=40, type=int)
    parser.add_argument("--until", default=float("inf"), type=float)
    parser.add_argument("--output", type=Path)
    parser.add_argument("--stats-only", action="store_true")
    args = parser.parse_args()
    out = args.output or OUT / "ber" / f"{table_key(args.table)}-{args.bank}.json"
    centers = dict(zip(SCENARIOS, args.center, strict=True)) if args.center else None
    summary = verify(args.table, args.bank, args.counts, args.jobs, out, args.span,
                     args.search_bank, args.search_count, args.until, centers,
                     stats_only=args.stats_only)
    return int(not all(summary["scenarios"].get(scenario, {}).get("status") == "pass"
                       for scenario in SCENARIOS))


if __name__ == "__main__":
    sys.exit(main())
