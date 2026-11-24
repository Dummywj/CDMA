#!/usr/bin/env python3
"""Seed-paired MATLAB measurement and reproducible crossing estimates."""

import argparse
from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
import os
from pathlib import Path
import random
import sys
import time
from collections import defaultdict

import numpy as np

from slot import OUT, ROOT, run

HERE = Path(__file__).resolve().parent
WIDTHS = ROOT / "hardware/link/widths"
WIDE = WIDTHS / "wide_f1.json"
BASE = WIDTHS / "final_rx.json"
FINAL = WIDTHS / "bisect/bisect_extreme.json"
SCENARIOS = {"awgn": (0., 2.512, 3.186), "qs7": (7., 15.167, .4472),
             "qs75": (7.5, 15.184, .4472)}
COUNTS = [1, 1, 2, 3, 4, 3, 2, 1]
EDGES = [-6, -2, 0, 1.5, 3, 5, 8]
SEARCH_OFFSET = .32


def write_json(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    temp = path.with_name(f"{path.name}.{os.getpid()}.tmp")
    temp.write_text(json.dumps(data, indent=2, allow_nan=False) + "\n")
    temp.replace(path)


def table_key(table):
    cfg = json.loads(Path(table).read_text()) if not isinstance(table, dict) else table
    params = {key: cfg[key] for key in ("nodes", "agc", "vit")}
    return hashlib.sha256(json.dumps(params, sort_keys=True).encode()).hexdigest()[:16]


def items(table, scenario, offset, bank, start, count, rate=9600):
    delay, base, _ = SCENARIOS[scenario]
    cfg = json.loads(Path(table).read_text())
    frontend = hashlib.sha256(json.dumps([cfg["nodes"], cfg["agc"]], sort_keys=True)
                              .encode()).hexdigest()[:16]
    directory = OUT / f"samples/{table_key(table)}/{bank}/{rate}/{scenario}/{offset:+.4f}"
    directory.mkdir(parents=True, exist_ok=True)
    soft_dir = OUT / f"soft/{frontend}/{bank}/{rate}/{scenario}/{offset:+.4f}"
    if rate == 9600:
        soft_dir.mkdir(parents=True, exist_ok=True)
    seed_base = 20_000_000 + 2_000_000 * bank + 300_000 * list(SCENARIOS).index(scenario)
    # Independent verification banks retain the original weak strata and add
    # bins that resolve errors in the upper fading tail.
    counts, edges = (COUNTS + [1, 1, 1, 1], EDGES + [11, 14, 17, 20]) if bank >= 50 else (COUNTS, EDGES)
    return [
        {
            "output": str(directory / f"{shard:05d}.json"),
            "table": str(Path(table).resolve()),
            "rate": rate,
            "delay": delay,
            "base": base,
            "offset": offset,
            "seed": seed_base + 200 * shard,
            "frames": 120 if not delay else 10,
            "counts": counts,
            "edges": edges,
            "soft_cache": str(soft_dir / f"{shard:05d}.mat") if rate == 9600 else "",
        }
        for shard in range(start, start + count)
    ]


def evaluate_batch(batch, deadline=None):
    digest = hashlib.sha256(json.dumps(batch).encode()).hexdigest()[:20]
    schedule = OUT / "schedules" / f"{digest}.json"
    write_json(schedule, batch)
    log_path = schedule.with_suffix(".log")
    with log_path.open("a") as log:
        quote = lambda path: str(path).replace("'", "''")
        command = f"addpath('{quote(HERE)}'); race_worker('{quote(schedule)}')"
        try:
            result = run(["matlab", "-singleCompThread", "-batch", command],
                         deadline=deadline, cwd=ROOT, stdout=log, stderr=log)
        except TimeoutError:
            return
    if result.returncode or any(not Path(item["output"]).is_file() for item in batch):
        raise RuntimeError(f"MATLAB shard failed. See {log_path}")


def evaluate(job_items, jobs=7, batch_size=2, deadline=None):
    outstanding = {item["output"]: item for item in job_items if not Path(item["output"]).is_file()}
    groups = defaultdict(list)
    for item in outstanding.values():
        groups[item["soft_cache"] or item["output"]].append(item)
    pending = []
    for group in groups.values():
        first = group[0]
        frame_cost = first["frames"] + 7
        if first["delay"]:
            frame_cost *= sum(first["counts"])
        exists = first["soft_cache"] and Path(first["soft_cache"]).is_file()
        weight = (.3 if exists else 1) * frame_cost + .025 * frame_cost * (len(group) - 1)
        pending.append((weight, group))
    if not pending:
        return 0

    # Keep shared front ends in a single MATLAB process and distribute long
    # calls across the slots before dispatching quick Viterbi replays.
    n_batches = min(jobs, max(1, -(-len(pending) // batch_size)))
    weighted = [[0., []] for _ in range(n_batches)]
    for weight, group in sorted(pending, key=lambda item: -item[0]):
        batch = min(weighted, key=lambda item: item[0])
        batch[0] += weight
        batch[1].extend(group)
    batches = [batch for _, batch in weighted]
    with ThreadPoolExecutor(jobs) as executor:
        futures = [executor.submit(evaluate_batch, batch, deadline) for batch in batches]
        for future in futures:
            future.result()
    return sum(Path(path).is_file() for path in outstanding)


def read_pairs(tables_offsets, scenario, bank, count, rate=9600, start=0):
    series = [items(table, scenario, offset, bank, start, count, rate)
              for table, offset in tables_offsets]
    pairs = []
    for group in zip(*series, strict=True):
        paths = [Path(item["output"]) for item in group]
        if not all(path.is_file() for path in paths):
            continue
        rows = [json.loads(path.read_text()) for path in paths]
        weights = np.atleast_1d(rows[0]["weights"])
        strata = np.array(rows[0]["stratum"])
        for row in rows[1:]:
            if not (np.array_equal(strata, row["stratum"])
                    and np.array_equal(weights, np.atleast_1d(row["weights"]))
                    and np.array_equal(rows[0]["bits"], row["bits"])):
                raise ValueError(f"Unpaired simulation records {paths}")
        errors = np.array([row["errors"] for row in rows], dtype=float)
        rate_by_unit = (errors / np.asarray(rows[0]["bits"])).T
        pairs.append((strata, rate_by_unit, weights))
    return pairs


def grouped_rates(pairs, scenario):
    if not pairs:
        return []
    weights = pairs[0][2]
    if scenario == "awgn":
        # Adjacent frames share AGC and tracking state. Resample whole runs.
        return [(1., np.array([rates.mean(axis=0) for _, rates, _ in pairs]))]
    return [(weight, np.concatenate([rates[strata == index] for strata, rates, _ in pairs]))
            for index, weight in enumerate(weights, 1)]


def point_and_bootstrap(pairs, scenario, simulations=4000):
    groups = grouped_rates(pairs, scenario)
    if not groups:
        return None, None
    point = sum(weight * values.mean(axis=0) for weight, values in groups)
    rng = np.random.default_rng(20261123)
    bootstrap = np.zeros((simulations, len(point)))
    for weight, values in groups:
        for start in range(0, simulations, 100):
            n = min(100, simulations - start)
            draw = rng.integers(0, len(values), size=(n, len(values)))
            bootstrap[start:start+n] += weight * values[draw].mean(axis=1)
    return point, bootstrap


def stats(table, scenario, offset, bank, count, rate=9600, parent=None, start=0):
    spec = [(WIDE, 0.), (table, offset)]
    if parent is not None:
        spec.append((parent, offset))
    pairs = read_pairs(spec, scenario, bank, count, rate, start)
    point, draws = point_and_bootstrap(pairs, scenario, 1600)
    if point is None:
        return None
    _, _, slope = SCENARIOS[scenario]
    if np.any(point <= 0):
        return {"shards": len(pairs), "ber": point.tolist(), "loss": None, "ci": None}
    loss = offset + np.log(point[1] / point[0]) / slope
    with np.errstate(divide="ignore", invalid="ignore"):
        sampled = offset + np.log(draws[:, 1] / draws[:, 0]) / slope
        sampled = sampled[np.isfinite(sampled)]
    ci = np.quantile(sampled, [.025, .975]).tolist() if len(sampled) >= .98 * len(draws) else None
    result = {"shards": len(pairs), "ber": point.tolist(), "loss": float(loss), "ci": ci}
    if parent is not None:
        direct = np.log(point[1] / point[2]) / slope
        with np.errstate(divide="ignore", invalid="ignore"):
            direct_draws = np.log(draws[:, 1] / draws[:, 2]) / slope
            direct_draws = direct_draws[np.isfinite(direct_draws)]
        result.update(delta=float(direct), delta_ci=np.quantile(direct_draws, [.025, .975]).tolist()
                      if len(direct_draws) >= .98 * len(draws) else None)
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("tables", nargs="+", type=Path)
    parser.add_argument("--scenario", nargs="+", default=list(SCENARIOS), choices=SCENARIOS)
    parser.add_argument("--offset", nargs="+", type=float, default=[SEARCH_OFFSET])
    parser.add_argument("--bank", type=int, default=0)
    parser.add_argument("--start", type=int, default=0)
    parser.add_argument("--count", type=int, default=3)
    parser.add_argument("--rate", type=int, default=9600, choices=[9600, 4800, 2400])
    parser.add_argument("--jobs", type=int, choices=range(1, 8), default=7)
    parser.add_argument("--batch-size", type=int, default=2)
    parser.add_argument("--stats-only", action="store_true")
    args = parser.parse_args()
    pending = [item for table in args.tables for scenario in args.scenario for offset in args.offset
               for item in items(table, scenario, offset, args.bank, args.start, args.count, args.rate)]
    random.Random(53).shuffle(pending)
    started = time.monotonic()
    if not args.stats_only:
        print(f"{evaluate(pending, args.jobs, args.batch_size)} shards, "
              f"{time.monotonic()-started:.1f} s", file=sys.stderr, flush=True)
    for table in args.tables:
        summary = {scenario: {offset: stats(table, scenario, offset, args.bank, args.count,
                                            args.rate, start=args.start)
                              for offset in args.offset}
                   for scenario in args.scenario}
        print(json.dumps({"table": str(table), "summary": summary}), flush=True)


if __name__ == "__main__":
    main()
