#!/usr/bin/env python3
"""Run seeded, restartable MATLAB shards. Invoke from the repository root."""
import argparse
from contextlib import contextmanager
import fcntl
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import subprocess
import time

HERE = Path("hardware/link/search/heuristic")
OUT = Path("results/link-search/heuristic")
SCENARIOS = ("awgn", "qs_integer", "qs_half")
SANITY = ("awgn_4800", "awgn_2400", "qs_integer_4800", "qs_integer_2400", "step_awgn", "step_qs")
TABLES = ("wide_f1", "heuristic_nosat", "heuristic_best")
ROUND2 = ("heuristic_aggressive", "aggressive_initial", "aggressive_front", "aggressive_rake", "aggressive_decoder")
MAX_MATLAB = 12


@contextmanager
def matlab_slot():
    """Share the local process limit across concurrent runner invocations."""
    slots = OUT / "slots"
    slots.mkdir(exist_ok=True)
    while True:
        for index in range(MAX_MATLAB):
            with (slots / str(index)).open("a") as lock:
                try:
                    fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
                except BlockingIOError:
                    continue
                yield
                return
        time.sleep(.25)


def run(job):
    mode, scenario, shard, table, accelerate = job
    name = f"{mode}_{scenario}_{table}_{shard:03}"
    completed = OUT / f"{name}.mat"
    if completed.is_file():
        return
    command = f"addpath('{HERE}'); heuristic_worker(\"{mode}\", \"{scenario}\", {shard}, \"{table}\", {str(accelerate).lower()});"
    locks = OUT / "jobs"
    locks.mkdir(exist_ok=True)
    with (locks / name).open("a") as job_lock:
        try:
            fcntl.flock(job_lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            return
        if completed.is_file():
            return
        with matlab_slot(), (OUT / f"{name}.log").open("w") as log:
            result = subprocess.run(["nice", "-n", "10", "matlab", "-singleCompThread", "-batch", command],
                                    stdout=log, stderr=subprocess.STDOUT)
        if result.returncode:
            raise RuntimeError(f"MATLAB failed. See {log.name}")
        print(name, flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=["ranges", "pilot", "ber", "sanity", "ratecheck"])
    parser.add_argument("--jobs", type=int, choices=range(1, MAX_MATLAB + 1), default=MAX_MATLAB)
    parser.add_argument("--table", choices=TABLES + ROUND2, action="append")
    parser.add_argument("--scenario", choices=SCENARIOS + SANITY, action="append")
    parser.add_argument("--accelerate", action="store_true", help="Use prepared, verified MEX kernels for BER")
    parser.add_argument("--shards", type=int, help="Last shard to schedule")
    parser.add_argument("--from-shard", type=int, default=1, help="First shard to schedule")
    args = parser.parse_args()
    if args.accelerate and args.mode in ("ranges", "sanity"):
        parser.error("Range and saturation audits use the native MATLAB paths")
    if args.from_shard < 1 or (args.shards is not None and args.shards < args.from_shard):
        parser.error("Shard bounds must be positive and ordered")
    OUT.mkdir(parents=True, exist_ok=True)
    if args.mode == "ranges":
        with matlab_slot():
            subprocess.run(["python3", HERE / "prepare_instrument.py"], check=True)
    tables = args.table or (TABLES[:1] if args.mode == "ranges" else TABLES)
    scenarios = args.scenario or {"ranges": SCENARIOS + SANITY, "sanity": SANITY,
                                  "ratecheck": ("awgn_4800",)}.get(args.mode, SCENARIOS)
    jobs = []
    for scenario in scenarios:
        qs = scenario.startswith("qs")
        shards = {"ranges": 4 if qs else 1, "pilot": 6 if qs else 4,
                  "ber": 21 if qs else 18, "sanity": 4 if qs else 1,
                  "ratecheck": 8}[args.mode]
        if args.mode == "ber" and scenario == "awgn" and args.shards:
            shards = args.shards
        jobs.extend((args.mode, scenario, shard, table, args.accelerate)
                    for shard in range(args.from_shard, min(shards, args.shards or shards) + 1)
                    for table in tables)
    with ThreadPoolExecutor(max_workers=args.jobs) as pool:
        list(pool.map(run, jobs))


if __name__ == "__main__":
    main()
