#!/usr/bin/env python3
"""Measure low-rate BER and native MATLAB AGC step/lock robustness."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import json
from pathlib import Path

from extreme_eval import BEST, HERE, OUT, RACE, SLOTS, atomic_json, logged, profile_id

SCENARIOS = tuple(
    f"{channel}_{rate}"
    for channel in ("awgn", "qs_integer", "qs_half")
    for rate in (4800, 2400)
) + ("step_awgn", "step_qs")


def run(variant, scenario, shard, directory):
    prefix = f"sanity_{scenario}_{variant}_{shard:03}"
    if (OUT / f"{prefix}.mat").is_file():
        return
    batch = f"""addpath('{HERE}'); heuristic_worker("sanity", "{scenario}", {shard}, "{variant}", false)"""
    logged(["matlab", "-singleCompThread", "-batch", batch], directory / f"{prefix}.log")


def verify(table, jobs):
    profile = json.loads(table.read_text())
    variant = "aggressive_extreme_" + profile_id(profile)
    atomic_json(OUT / "profiles" / f"{variant}.json", profile)
    directory = RACE / "sanity" / profile_id(profile)
    directory.mkdir(parents=True, exist_ok=True)
    result = directory / "summary.json"
    tasks = [(v, s, i, directory) for s in SCENARIOS for v in ("wide_f1", variant)
             for i in range(1, 5 if s.startswith("qs_") else 2)]
    with ThreadPoolExecutor(max_workers=jobs) as pool:
        list(pool.map(lambda task: run(*task), tasks))
    batch = f"""addpath('{HERE}'); extreme_sanity("{variant}", "{result}")"""
    logged(["matlab", "-singleCompThread", "-batch", batch], directory / "summary.log")
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("table", type=Path, default=BEST, nargs="?")
    parser.add_argument("--jobs", type=int, choices=range(1, SLOTS + 1), default=SLOTS)
    args = parser.parse_args()
    result = verify(args.table, args.jobs)
    print(result)
    print(result.read_text(), end="")


if __name__ == "__main__":
    main()
