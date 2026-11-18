#!/usr/bin/env python3
"""Minimize the frozen area model under the two independent noise bounds."""

import argparse
import json
import math
from fractions import Fraction
from pathlib import Path


SCENARIOS = ("C", "D")


def solve(model):
    stage_order = model["stage_order"]
    stages = [sorted(model["options"][stage], key=lambda item: item["drop"])
              for stage in stage_order]
    if not stages or any(not options for options in stages):
        raise ValueError("Every stage must contain at least one option.")
    for stage, options in zip(stage_order, stages):
        for before, after in zip(options, options[1:]):
            if (before["saving"] > after["saving"]
                    or any(before["noise_ratio"][case] > after["noise_ratio"][case]
                           for case in SCENARIOS)):
                raise ValueError(f"Nonmonotonic options for {stage}.")

    last_stage = len(stages) - 1
    budget = model["budget_ratio"]
    min_noise = [{case: 0 for case in SCENARIOS} for _ in range(len(stages) + 1)]
    max_saving = [0] * (len(stages) + 1)
    for depth in reversed(range(len(stages))):
        first, last = stages[depth][0], stages[depth][-1]
        for case in SCENARIOS:
            min_noise[depth][case] = (
                first["noise_ratio"][case] + min_noise[depth + 1][case]
            )
        max_saving[depth] = last["saving"] + max_saving[depth + 1]

    counts = {
        "total_configurations": math.prod(map(len, stages)),
        "prefixes_visited": 0,
        "prefixes_pruned_by_budget": 0,
        "prefixes_pruned_by_saving": 0,
        "bisection_calls": 0,
        "bisection_probes": 0,
    }
    best = None

    def search(depth, levels, saving, noise):
        nonlocal best
        counts["prefixes_visited"] += 1
        if any(noise[case] + min_noise[depth][case] > budget for case in SCENARIOS):
            counts["prefixes_pruned_by_budget"] += 1
            return
        if best is not None and saving + max_saving[depth] <= best["saving"]:
            counts["prefixes_pruned_by_saving"] += 1
            return

        options = stages[depth]
        if depth == last_stage:
            # Find the first failing option. Both noise sums increase with drop,
            # and the preceding feasible option has the most saving in this prefix.
            counts["bisection_calls"] += 1
            low, high = 0, len(options)
            while low < high:
                mid = (low + high) // 2
                counts["bisection_probes"] += 1
                if all(noise[case] + options[mid]["noise_ratio"][case] <= budget
                       for case in SCENARIOS):
                    low = mid + 1
                else:
                    high = mid

            candidate = options[low - 1]
            candidate_saving = saving + candidate["saving"]
            if best is None or candidate_saving > best["saving"]:
                best = {
                    "levels": [*levels, candidate["level"]],
                    "saving": candidate_saving,
                    "noise_ratio": {
                        case: noise[case] + candidate["noise_ratio"][case]
                        for case in SCENARIOS
                    },
                }
            return

        for option in reversed(options):
            search(
                depth + 1,
                (*levels, option["level"]),
                saving + option["saving"],
                {case: noise[case] + option["noise_ratio"][case] for case in SCENARIOS},
            )

    search(0, (), 0, dict.fromkeys(SCENARIOS, 0))
    if best is None:
        raise ValueError("There is no feasible configuration.")

    noise = {case: float(best["noise_ratio"][case]) for case in SCENARIOS}
    return {
        "stage_order": stage_order,
        "levels": best["levels"],
        "cost": float(model["baseline_cost"] - best["saving"]),
        "saving": float(best["saving"]),
        "noise_ratio": noise,
        "loss_db": {case: 10 * math.log1p(noise[case]) / math.log(10)
                    for case in SCENARIOS},
        "counts": counts,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("model", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    # Fractions preserve JSON decimal values in feasibility and objective comparisons.
    model = json.loads(args.model.read_text(), parse_float=Fraction)
    result = solve(model)
    args.output.write_text(json.dumps(result, indent=2) + "\n")


if __name__ == "__main__":
    main()
