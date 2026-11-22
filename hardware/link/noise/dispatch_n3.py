#!/usr/bin/env python3
"""Schedule pending N3 shards across measured host capacities."""
import argparse
import csv
import json

from gen_n3_jobs import N3, SCENARIOS


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--local", type=int, default=14)
    parser.add_argument("--cherry", type=int, default=18)
    parser.add_argument("--local-cost", type=float, nargs=2, metavar=("AWGN", "QS"),
                        help="Measured seconds per shard on the local host")
    parser.add_argument("--cherry-cost", type=float, nargs=2, metavar=("AWGN", "QS"),
                        help="Measured seconds per shard on cherry")
    parser.add_argument("--curve-only", action="store_true", help="Schedule the wide AWGN curve check")
    parser.add_argument("--shard-limit", type=int, help="Schedule only the first N shards of each job")
    parser.add_argument("--phase", choices=("n3", "n5"), default="n3")
    args = parser.parse_args()
    assert 0 <= args.local <= 14 and 0 <= args.cherry <= 18 and args.local + args.cherry > 0
    if (args.local_cost is None) != (args.cherry_cost is None):
        parser.error("Give both hosts' measured costs to use elapsed-time scheduling")
    directory = N3.with_name(args.phase)
    manifest = json.loads((directory / "manifest.json").read_text())
    default_cost = (207, (12 + 7) * sum(manifest["qs_allocation"]))
    costs = ([args.local_cost or default_cost] * args.local
             + [args.cherry_cost or default_cost] * args.cherry)
    schedules = [[] for _ in range(args.local + args.cherry)]
    loads = [0 for _ in schedules]
    pending = []
    for index, job in enumerate(manifest["jobs"], 1):
        if job["replay"] or (job["group"] == "curve") != args.curve_only:
            continue
        shards = directory / "shards" / job["id"]
        shards.mkdir(parents=True, exist_ok=True)
        qs = job["scenario"] != SCENARIOS[0]
        target = min(job["shards"], args.shard_limit or job["shards"])
        for shard in range(1, target + 1):
            if shard >= job.get("first_shard", 1) and not (shards / f"{shard:05d}.json").is_file():
                pending.append((shard, qs, index))
    # Start every point, then finish the operating-region and pilot experiments.
    # Schedule the paired wide run early so intermediate CIs are available.
    groups = {index: job["group"] for index, job in enumerate(manifest["jobs"], 1)}
    pending.sort(key=lambda item: (
        item[0] > 2 and groups[item[2]] == "rerun",
        item[0], groups[item[2]] != "ref", -item[1]))
    for shard, qs, index in pending:
        worker = min(range(len(schedules)), key=lambda slot: loads[slot] + costs[slot][qs])
        schedules[worker].append((index, shard))
        loads[worker] += costs[worker][qs]
    output = directory / "schedule"
    output.mkdir(exist_ok=True)
    for worker, schedule in enumerate(schedules):
        host = "local" if worker < args.local else "cherry"
        number = worker + 1 if host == "local" else worker + 1 - args.local
        prefix = "curve_" if args.curve_only else ""
        with (output / f"{prefix}{host}{number:02d}.csv").open("w") as file:
            csv.writer(file).writerows(schedule)
    units = "seconds" if args.local_cost else "simulated frames"
    print(f"{len(pending)} pending shards, {max(loads):,.0f} {units} on busiest worker")


if __name__ == "__main__":
    main()
