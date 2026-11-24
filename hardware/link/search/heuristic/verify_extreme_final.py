#!/usr/bin/env python3
"""Run and record the independent BER, low-rate, step, and bit-exact RTL checks."""
import argparse
from concurrent.futures import ThreadPoolExecutor, as_completed
import json
from pathlib import Path
import subprocess

from extreme_eval import BEST, RACE, SLOTS, atomic_json, evaluate, profile_id
from verify_extreme_rtl import DEFAULT_LIBERTY, map_area, verify as verify_rtl, width_dir
from verify_extreme_sanity import verify as verify_sanity


def run_ber(profile, jobs, scale):
    key = profile_id(profile)
    result = evaluate([profile], "final", jobs, scale=scale)[key]
    # If a scenario lacks precision, keep every original observation and add fresh shards.
    for scenario, row in result.copy().items():
        if row.get("half_width", 0) > 0.04 and row.get("loss", 1) < 0.40 and scale < 2.5:
            required = (row["half_width"] / 0.038) ** 2
            enlarged = min(2.5, scale * max(1.25, required))
            result[scenario] = evaluate([profile], "final", jobs, scale=enlarged,
                                        scenarios=(scenario,))[key][scenario]
    return result


def passes_ber(ber):
    return all(row.get("bracketed") and row.get("half_width", 1) <= 0.04
               and row.get("high", 1) < 0.40
               and row["mean_lock"] >= row["wide_mean_lock"] - 0.02
               for row in ber.values())


def steps_valid(sanity):
    for scenario in ("step_awgn", "step_qs"):
        row = sanity[scenario]["extreme"]
        if not row["all_frames_fully_locked"]:
            return False
        for edge in row["steps"]:
            power_change = edge["power_after_db"] - edge["power_before_db"]
            gain_change = edge["gain_after_db"] - edge["gain_before_db"]
            if edge["settling_ms"] is None or gain_change * power_change >= 0:
                return False
    return True


def verify(table, jobs, scale, synth):
    profile = json.loads(table.read_text())
    key = profile_id(profile)
    directory = width_dir(table)
    output = RACE / "final" / key
    output.mkdir(parents=True, exist_ok=True)
    row = {"profile_id": key, "width_table": str(table)}
    with ThreadPoolExecutor(max_workers=4) as pool:
        tasks = {
            "ber": pool.submit(run_ber, profile, jobs, scale),
            "rtl": pool.submit(verify_rtl, table, directory, min(jobs, 3)),
            "sanity_path": pool.submit(verify_sanity, table, min(jobs, 3)),
        }
        if synth:
            tasks["area"] = pool.submit(
                lambda: {mode: map_area(directory, mode, DEFAULT_LIBERTY, {}) for mode in ("dff", "sram22")}
            )
        names = {task: name for name, task in tasks.items()}
        for task in as_completed(names):
            name = names[task]
            try:
                result = task.result()
                if name == "sanity_path":
                    row["sanity"] = json.loads(result.read_text())
                else:
                    row[name] = result
            except (OSError, RuntimeError, ValueError, AssertionError, subprocess.CalledProcessError) as exc:
                row.setdefault("errors", {})[name] = str(exc)
            atomic_json(output / "verification.json", row)
    row["passes_ber"] = "ber" in row and passes_ber(row["ber"])
    row["passes_steps"] = "sanity" in row and steps_valid(row["sanity"])
    atomic_json(output / "verification.json", row)
    return row


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("table", type=Path, nargs="?", default=BEST)
    parser.add_argument("--jobs", type=int, choices=range(1, SLOTS + 1), default=SLOTS)
    parser.add_argument("--scale", type=float, default=1.0)
    parser.add_argument("--synth", action="store_true")
    args = parser.parse_args()
    if not 1 <= args.scale <= 2.5:
        parser.error("--scale must be between 1 and 2.5")
    row = verify(args.table.resolve(), args.jobs, args.scale, args.synth)
    print(json.dumps(row, indent=2, allow_nan=False))
    return int(not (row["passes_ber"] and row["passes_steps"] and "rtl" in row))


if __name__ == "__main__":
    raise SystemExit(main())
