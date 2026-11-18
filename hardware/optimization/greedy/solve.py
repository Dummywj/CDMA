#!/usr/bin/env python3
"""Greedily select integer precision levels under both noise budgets."""

import argparse
import json
import math
from pathlib import Path


CHANNELS = ("C", "D")


def totals(selected):
    saving = math.fsum(option["saving"] for option in selected)
    ratios = {
        channel: math.fsum(option["noise_ratio"][channel] for option in selected)
        for channel in CHANNELS
    }
    return saving, ratios


def solve(model):
    stages = model["stage_order"]
    options = [
        sorted(model["options"][stage], key=lambda option: option["drop"])
        for stage in stages
    ]
    budget = model["budget_ratio"]
    selected_indices = [0] * len(stages)
    selected = [stage_options[0] for stage_options in options]
    saving, ratios = totals(selected)
    if any(ratio > budget for ratio in ratios.values()):
        raise ValueError("Baseline exceeds a noise budget")

    trace = []
    while True:
        best = None
        for index, stage_options in enumerate(options):
            next_index = selected_indices[index] + 1
            if next_index == len(stage_options):
                continue

            option = stage_options[next_index]
            current = selected[index]
            delta_saving = option["saving"] - current["saving"]
            if delta_saving <= 0:
                continue

            proposed = selected.copy()
            proposed[index] = option
            proposed_saving, proposed_ratios = totals(proposed)
            if any(ratio > budget for ratio in proposed_ratios.values()):
                continue

            consumption = {
                channel: (
                    (proposed_ratios[channel] - ratios[channel])
                    / (budget - ratios[channel])
                    if proposed_ratios[channel] > ratios[channel]
                    else 0.0
                )
                for channel in CHANNELS
            }
            # Rate each step by the larger fraction of remaining budget used.
            max_consumption = max(consumption.values())
            score = delta_saving / max_consumption if max_consumption else math.inf
            if best is None or score > best[0]:
                best = score, index, proposed, proposed_saving, proposed_ratios, consumption

        if best is None:
            break

        score, index, proposed, new_saving, new_ratios, consumption = best
        trace.append(
            {
                "stage": stages[index],
                "from_level": selected[index]["level"],
                "to_level": proposed[index]["level"],
                "saving_increment": new_saving - saving,
                "remaining_budget_fraction_used": consumption,
                "score": score if math.isfinite(score) else None,
                "saving": new_saving,
                "noise_ratio": new_ratios,
            }
        )
        selected_indices[index] += 1
        selected, saving, ratios = proposed, new_saving, new_ratios

    return {
        "stage_order": stages,
        "levels": [option["level"] for option in selected],
        "cost": model["baseline_cost"] - saving,
        "saving": saving,
        "noise_ratio": ratios,
        "loss_db": {
            channel: 10 * math.log1p(ratio) / math.log(10)
            for channel, ratio in ratios.items()
        },
        "trace": trace,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("model", metavar="MODEL", type=Path)
    parser.add_argument("output", metavar="OUTPUT", type=Path)
    args = parser.parse_args()

    model = json.loads(args.model.read_text(encoding="utf-8"))
    result = solve(model)
    args.output.write_text(
        json.dumps(result, indent=2, allow_nan=False) + "\n", encoding="utf-8"
    )


if __name__ == "__main__":
    main()
