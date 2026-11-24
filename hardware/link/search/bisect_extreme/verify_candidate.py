#!/usr/bin/env python3
"""Freeze one table and run independent formal link and hardware checks."""

import argparse
from concurrent.futures import ThreadPoolExecutor, as_completed
import json
from pathlib import Path
import subprocess
import sys

from measure import FINAL, HERE, OUT, ROOT, SCENARIOS, table_key, write_json
from search import log_event
from slot import run
from verify_ber import verify as verify_ber
from verify_macro import installed_macro_libs, synth_macro
from verify_robustness import verify as verify_robustness
from verify_rtl import check as verify_rtl

LINK = ROOT / "hardware/link"


def synth_dff(table, directory, deadline):
    directory.mkdir(parents=True, exist_ok=True)
    with (directory / "synthesis.log").open("a") as log:
        run([sys.executable, LINK / "verify/synthesis.py", table, "--output", directory,
             "--reuse-netlists"], cwd=ROOT, stdout=log, stderr=log, check=True, deadline=deadline)
    return json.loads((directory / table.stem / "summary.json").read_text())


def check_parity(table, verification, deadline):
    accelerated = OUT / "fast"
    level = 0
    if (accelerated / "parity-passed").exists():
        level = 2 if (accelerated / "search-parity-passed").exists() else 1
        if level == 2 and (accelerated / "tx-parity-passed").exists():
            level = 3
    quote = lambda value: str(value).replace("'", "''")
    command = f"addpath('{quote(HERE)}'); race_parity('{quote(table)}',9600,{level})"
    with (verification / "parity.log").open("w") as log:
        run(["matlab", "-singleCompThread", "-batch", command], stdout=log, stderr=log,
            cwd=ROOT, check=True, deadline=deadline)
    return True


def verify(table, bank, counts, jobs, deadline, centers=None):
    key = table_key(table)
    verification = OUT / "verification" / f"{key}-{bank}"
    frozen = verification / "bisect_extreme.json"
    write_json(frozen, json.loads(table.read_text()))
    summaries = {"key": key, "bank": bank, "overall": False}
    macro_libs = installed_macro_libs()

    with ThreadPoolExecutor(6) as executor:
        tasks = {
            "ber": executor.submit(verify_ber, frozen, bank, counts, jobs, verification / "ber.json",
                                   .18, 0, 50, deadline or float("inf"), centers=centers),
            "rtl": executor.submit(verify_rtl, frozen, verification / "rtl", deadline),
            "dff_area": executor.submit(synth_dff, frozen, verification / "synthesis", deadline),
            "macro_area": executor.submit(synth_macro, frozen, verification / "sram22", macro_libs, deadline),
            "robustness": executor.submit(verify_robustness, frozen, 3, 3, 101,
                                          verification / "robustness", deadline),
            "matlab_parity": executor.submit(check_parity, frozen, verification, deadline),
        }
        names = {task: name for name, task in tasks.items()}
        for task in as_completed(names):
            name = names[task]
            try:
                summaries[name] = task.result()
            except (RuntimeError, OSError, ValueError, subprocess.CalledProcessError) as error:
                summaries[name] = {"error": str(error)}
            write_json(verification / "summary.json", summaries)

    scenarios = summaries["ber"].get("scenarios", {})
    all_ber = len(scenarios) == 3 and all(value["status"] == "pass" for value in scenarios.values())
    summaries["overall"] = (all_ber and summaries["rtl"] is True
                            and summaries["robustness"].get("passed", False)
                            and "mapped" in summaries["dff_area"]
                            and "sky130_cells_um2" in summaries["macro_area"]
                            and summaries["matlab_parity"] is True)
    write_json(verification / "summary.json", summaries)
    log_event("formal_verification", key=key, bank=bank, passed=summaries["overall"],
              path=str(verification.relative_to(ROOT)))
    print(f"{key} formal status {summaries['overall']} ({verification})", flush=True)
    return summaries["overall"]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("table", nargs="?", type=Path, default=FINAL)
    parser.add_argument("--bank", type=int, default=70)
    parser.add_argument("--counts", nargs="+", type=int, default=[24, 36, 52])
    parser.add_argument("--counts-by-scenario", nargs=3, type=int,
                        metavar=("AWGN", "QS7", "QS75"))
    parser.add_argument("--centers", nargs=3, type=float, metavar=("AWGN", "QS7", "QS75"))
    parser.add_argument("--jobs", type=int, choices=range(1, 8), default=4)
    parser.add_argument("--deadline", type=float)
    args = parser.parse_args()
    counts = (dict(zip(SCENARIOS, args.counts_by_scenario, strict=True))
              if args.counts_by_scenario else args.counts)
    centers = dict(zip(SCENARIOS, args.centers, strict=True)) if args.centers else None
    return 0 if verify(args.table, args.bank, counts, args.jobs, args.deadline, centers) else 1


if __name__ == "__main__":
    sys.exit(main())
