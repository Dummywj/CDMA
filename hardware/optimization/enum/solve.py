#!/usr/bin/env python3
"""Enumerate every stage configuration in the supplied CDMA cost model."""

import argparse
from fractions import Fraction
from itertools import product
import json
import math
from pathlib import Path


def solve(model):
    channels = ("C", "D")
    stage_order = model["stage_order"]
    stage_options = [model["options"][stage] for stage in stage_order]
    budget = model["budget_ratio"]
    baseline = model["baseline_cost"]
    total = 0
    feasible = 0
    optimal = 0
    best_cost = None

    for options in product(*stage_options):
        total += 1
        noise = {
            channel: sum(option["noise_ratio"][channel] for option in options)
            for channel in channels
        }
        if any(ratio > budget for ratio in noise.values()):
            continue

        feasible += 1
        saving = sum(option["saving"] for option in options)
        cost = baseline - saving
        if best_cost is None or cost < best_cost:
            best_cost = cost
            best_levels = [option["level"] for option in options]
            best_noise = noise
            best_saving = saving
            optimal = 1
        elif cost == best_cost:
            optimal += 1

    if best_cost is None:
        raise ValueError("no configuration satisfies both noise budgets")

    return {
        "stage_order": stage_order,
        "levels": best_levels,
        "cost": float(best_cost),
        "loss_db": {
            channel: 10 * math.log1p(float(ratio)) / math.log(10)
            for channel, ratio in best_noise.items()
        },
        "saving": float(best_saving),
        "noise_ratio": {channel: float(ratio) for channel, ratio in best_noise.items()},
        "combination_counts": {
            "total": total,
            "feasible": feasible,
            "infeasible": total - feasible,
            "optimal": optimal,
        },
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("model", metavar="MODEL", type=Path)
    parser.add_argument("output", metavar="OUTPUT", type=Path)
    args = parser.parse_args()

    with args.model.open(encoding="utf-8") as source:
        model = json.load(source, parse_float=Fraction)
    try:
        result = solve(model)
    except ValueError as error:
        parser.error(str(error))
    args.output.write_text(json.dumps(result, indent=2) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
