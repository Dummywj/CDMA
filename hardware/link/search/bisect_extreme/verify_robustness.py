#!/usr/bin/env python3
"""Compare low-rate lock and BER, then measure AGC recovery under power steps."""

import argparse
from collections import defaultdict
from concurrent.futures import ThreadPoolExecutor
import json
from pathlib import Path
import sys

import numpy as np

from measure import FINAL, HERE, OUT, ROOT, SCENARIOS, WIDE, evaluate, items, write_json
from slot import run


def low_rate(table, bank, rate, scenario, count):
    rows = [json.loads(Path(job["output"]).read_text())
            for job in items(table, scenario, 0., bank, 0, count, rate)]
    weights = np.atleast_1d(rows[0]["weights"])
    errors = np.zeros(len(weights))
    bits = np.zeros(len(weights))
    active = np.zeros(len(weights))
    frames = np.zeros(len(weights))
    for row in rows:
        bins = np.array(row["stratum"], dtype=int) - 1
        np.add.at(errors, bins, row["errors"])
        np.add.at(bits, bins, row["bits"])
        np.add.at(active, bins if scenario != "awgn" else [0], row["active"])
        np.add.at(frames, bins, np.array(row["bits"]) / {4800: 88, 2400: 40}[rate])
    ber = errors / bits
    lock = active / frames
    return dict(ber=float(weights @ ber), lock=float(weights @ lock), per_stratum_ber=ber.tolist(),
                per_stratum_lock=lock.tolist(), bits=int(bits.sum()), errors=int(errors.sum()))


def power_step(table, output, deadline=None):
    path = output / "power-step.json"
    log_path = output / "power-step.log"
    with log_path.open("w") as log:
        quote = lambda value: str(value).replace("'", "''")
        command = f"addpath('{quote(HERE)}'); race_step('{quote(table)}','{quote(path)}')"
        run(["matlab", "-singleCompThread", "-batch", command],
            cwd=ROOT, stdout=log, stderr=log, check=True, deadline=deadline)
    return json.loads(path.read_text())


def verify(table, count, jobs, bank, output, deadline=None):
    output.mkdir(parents=True, exist_ok=True)
    rates = (4800, 2400)
    specs = [
        (width, rate, scenario)
        for rate in rates for scenario in SCENARIOS for width in (WIDE, table)
    ]
    schedule = [job for width, rate, scenario in specs
                for job in items(width, scenario, 0., bank, 0, count, rate)]
    with ThreadPoolExecutor(1) as executor:
        step_future = executor.submit(power_step, table, output, deadline)
        evaluate(schedule, max(1, jobs - 1), deadline=deadline)
        power = step_future.result()
    low = defaultdict(dict)
    low_pass = True
    for rate in rates:
        for scenario in SCENARIOS:
            candidate = low_rate(table, bank, rate, scenario, count)
            wide = low_rate(WIDE, bank, rate, scenario, count)
            # Operational smoke thresholds for a small finite sample.
            status = candidate["ber"] <= max(.02, 4. * wide["ber"])
            status &= candidate["per_stratum_lock"][-1] == 1
            status &= candidate["per_stratum_ber"][-1] <= max(.02, 4. * wide["per_stratum_ber"][-1])
            low[rate][scenario] = dict(candidate=candidate, wide=wide, passed=bool(status))
            low_pass &= bool(status)
    step_pass = True
    for channel in power.values():
        candidate, wide = channel["candidate"], channel["wide"]
        error = np.array(candidate["settled_gain_db"]) - candidate["baseline_gain_db"]
        expected = -np.array(candidate["transition_power_db"])
        settles = np.all(np.abs(error - expected) <= 1.)
        latency = np.array(candidate["settling_ms"]) <= np.array(wide["settling_ms"]) + 5.
        channel["passed"] = bool(candidate["locked_frames"] == candidate["frames"]
                                 and settles and np.all(latency))
        step_pass &= channel["passed"]
    return {"low_rate": dict(low), "power_step": power, "passed": low_pass and step_pass}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("table", nargs="?", default=FINAL, type=Path)
    parser.add_argument("--bank", default=101, type=int)
    parser.add_argument("--count", default=3, type=int)
    parser.add_argument("--jobs", default=7, type=int, choices=range(2, 8))
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    output = (args.output or OUT / "robustness" / args.table.stem).resolve()
    result = verify(args.table.resolve(), args.count, args.jobs, args.bank, output)
    write_json(output / "summary.json", result)
    return 0 if result["passed"] else 1


if __name__ == "__main__":
    sys.exit(main())
