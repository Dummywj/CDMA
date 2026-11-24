#!/usr/bin/env python3
"""Run paired MATLAB/MEX BER shards and calculate stratified crossing intervals."""
import argparse
from concurrent.futures import ThreadPoolExecutor
from contextlib import contextmanager
from dataclasses import dataclass
import fcntl
import hashlib
import itertools
import json
import math
import os
from pathlib import Path
import subprocess
import time

import numpy as np

from run import HERE, OUT, SCENARIOS

RACE = OUT / "extreme"
WIDTHS = Path("hardware/link/widths")
WIDE = WIDTHS / "wide_f1.json"
START = WIDTHS / "heuristic/heuristic_aggressive.json"
BEST = WIDTHS / "heuristic/heuristic_extreme.json"
SLOTS = 7
REPLAY_READY = OUT / "extreme_mex/verified"
REPLAY_TIERS = ("screen", "confirm", "audit")


@dataclass(frozen=True)
class Tier:
    seed: int
    awgn_shards: int
    awgn_frames: int
    qs_shards: int
    qs_frames: int
    qs_counts: tuple[int, ...]
    two_points: bool


TIERS = {
    "screen": Tier(21300000, 2, 75, 2, 6, (1, 1, 1, 1, 1, 1, 1, 1), False),
    "confirm": Tier(21500000, 8, 90, 6, 8, (1, 1, 1, 2, 2, 1, 1, 1), True),
    "audit": Tier(21700000, 32, 120, 24, 12, (1, 1, 1, 2, 2, 1, 1, 1), True),
    "final": Tier(22100000, 72, 120, 32, 12, (1, 1, 1, 2, 2, 1, 1, 1), True),
}
POINTS = {
    "awgn": (2.28, 2.59, 2.86),
    "qs_integer": (14.84, 15.43, 15.87),
    "qs_half": (14.86, 15.45, 15.89),
}
# Slopes from Round 2 wide_f1 only approximate the one-point screening loss.
SCREEN_SLOPES = dict(zip(SCENARIOS, (3.236, 0.420, 0.429), strict=True))


def atomic_json(path, value):
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(f"{path.suffix}.{os.getpid()}.tmp")
    tmp.write_text(json.dumps(value, indent=2, allow_nan=False) + "\n")
    tmp.replace(path)


def profile_id(profile):
    body = {k: profile[k] for k in ("nodes", "agc", "vit")}
    return hashlib.sha256(json.dumps(body, sort_keys=True).encode()).hexdigest()[:16]


def frontend_id(profile):
    body = {k: profile[k] for k in ("nodes", "agc")}
    return hashlib.sha256(json.dumps(body, sort_keys=True).encode()).hexdigest()[:16]


@contextmanager
def slot():
    """Hold one of the seven shared worktree slots through the child lifetime."""
    slots = OUT / "slots"
    slots.mkdir(parents=True, exist_ok=True)
    while True:
        for index in range(SLOTS):
            with (slots / str(index)).open("a") as lock:
                try:
                    fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
                except BlockingIOError:
                    continue
                yield lock.fileno()
                return
        time.sleep(0.2)


def logged(command, log, env=None, cwd=None):
    with slot() as fd, log.open("w") as stream:
        subprocess.run(["nice", "-n", "10", *command], pass_fds=(fd,),
                       env=env, cwd=cwd, stdout=stream, stderr=subprocess.STDOUT, check=True)


def shard(profiles, tier_name, scenario, index):
    tier = TIERS[tier_name]
    identifier = frontend_id(profiles[0])
    tier_dir = RACE / tier_name
    trace_dir = tier_dir / "trace" / identifier / scenario
    trace_dir.mkdir(parents=True, exist_ok=True)
    trace = trace_dir / f"{index:03}.mat"
    outputs = {profile_id(p): tier_dir / profile_id(p) / scenario / f"{index:03}.json" for p in profiles}
    with trace.with_suffix(".lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        remaining = [(p, outputs[profile_id(p)]) for p in profiles if not outputs[profile_id(p)].is_file()]
        if not remaining:
            return {key: json.loads(path.read_text()) for key, path in outputs.items()}
        profile, output = remaining[0]
        for _, path in remaining:
            path.parent.mkdir(parents=True, exist_ok=True)
        low, middle, high = POINTS[scenario]
        job = {
            "scenario": scenario, "shard": index, "profile": profile,
            "seed": tier.seed + 20_000 * SCENARIOS.index(scenario), "counts": tier.qs_counts,
            "frames": tier.awgn_frames if scenario == "awgn" else tier.qs_frames,
            "snrs": [low, high] if tier.two_points else [middle],
            "output": str(output),
        }
        use_replay = (tier_name in REPLAY_TIERS and REPLAY_READY.exists()
                      and (len(profiles) > 1 or trace.is_file()))
        if use_replay:
            targets = remaining if trace.is_file() else remaining[1:]
            job["trace"] = str(trace)
            job["targets"] = [{"vit": p["vit"], "output": str(path)} for p, path in targets]
        job_path = output.with_suffix(".job")
        atomic_json(job_path, job)
        matlab = f"addpath('{HERE}'); extreme_worker('{job_path}');"
        logged(["matlab", "-singleCompThread", "-batch", matlab], output.with_suffix(".log"))
        return {key: json.loads(path.read_text()) for key, path in outputs.items()}


def collect(profiles, tier_name, jobs=SLOTS, *, scale=1, scenarios=SCENARIOS):
    """Share cached shard results across candidates. A larger scale adds same-tier seeds."""
    tier = TIERS[tier_name]
    group_replay = tier_name in REPLAY_TIERS and REPLAY_READY.exists()
    grouping = {}
    for profile in profiles:
        key = frontend_id(profile) if group_replay else profile_id(profile)
        grouping.setdefault(key, []).append(profile)
    tasks = []
    awgn_shards = math.ceil(scale * tier.awgn_shards)
    qs_shards = math.ceil(scale * tier.qs_shards)
    for index in range(1, max(awgn_shards, qs_shards) + 1):
        for scenario, group in itertools.product(scenarios, grouping.values()):
            limit = awgn_shards if scenario == "awgn" else qs_shards
            if index <= limit:
                tasks.append((group, tier_name, scenario, index))
    results = {(profile_id(p), s): [] for p, s in itertools.product(profiles, scenarios)}
    with ThreadPoolExecutor(max_workers=jobs) as executor:
        for task, records in zip(tasks, executor.map(lambda args: shard(*args), tasks), strict=True):
            for key, record in records.items():
                results[(key, task[2])].append(record)
    return results


def dataset(records):
    first = records[0]
    snrs = np.atleast_1d(first["snrs"])
    weights = np.atleast_1d(first["weights"])
    assert all(r["snrs"] == first["snrs"] and r["weights"] == first["weights"] for r in records)
    strata = np.concatenate([np.atleast_1d(r["strata"]) for r in records])
    fields = {}
    for field in ("errors", "bits", "lock", "active"):
        fields[field] = np.concatenate([np.asarray(r[field]).reshape(-1, len(snrs)) for r in records])
    return snrs, weights, strata, fields


def crossing(snrs, ber):
    with np.errstate(divide="ignore", invalid="ignore"):
        log_ber = np.log(ber)
        slope = (log_ber[..., 1] - log_ber[..., 0]) / (snrs[1] - snrs[0])
        return np.where(slope < 0, snrs[0] + (np.log(0.001) - log_ber[..., 0]) / slope, np.nan)


def summarize(records, reference, scenario, draws=0):
    snrs, weights, strata, test = dataset(records)
    ref_snrs, ref_weights, ref_strata, ref = dataset(reference)
    assert np.array_equal(snrs, ref_snrs) and np.array_equal(weights, ref_weights)
    assert np.array_equal(strata, ref_strata) and np.array_equal(test["bits"], ref["bits"])
    observed = np.stack([test["errors"], ref["errors"]], axis=1) / test["bits"][:, None, :]
    rates = np.zeros((2, len(snrs)))
    sampled = np.zeros((draws, 2, len(snrs)))
    rng = np.random.default_rng(22311117)
    for stratum, weight in enumerate(weights, 1):
        group = observed[strata == stratum]
        rates += weight * group.mean(axis=0)
        for start in range(0, draws, 100):
            stop = min(start + 100, draws)
            indices = rng.integers(0, len(group), size=(stop - start, len(group)))
            sampled[start:stop] += weight * group[indices].mean(axis=1)
    row = {"snrs": snrs.tolist(), "ber": rates[0].tolist(), "wide_ber": rates[1].tolist(),
           "units": len(strata), "bits_per_point": test["bits"].sum(axis=0).tolist(),
           "min_lock": float(test["lock"].min()), "mean_lock": float(test["lock"].mean()),
           "mean_active": float(test["active"].mean()),
           "wide_mean_lock": float(ref["lock"].mean())}
    if len(snrs) == 1:
        loss = np.log(max(rates[0, 0], 1e-12) / max(rates[1, 0], 1e-12)) / SCREEN_SLOPES[scenario]
        return dict(row, loss=float(loss))
    point = crossing(snrs, rates)
    if not np.all(np.isfinite(point)):
        return dict(row, loss=None, bracketed=False)
    row.update(loss=float(point[0] - point[1]), crossing=float(point[0]),
               wide_crossing=float(point[1]), bracketed=bool(np.all((point >= snrs[0]) & (point <= snrs[-1]))))
    if draws:
        boot = crossing(snrs, sampled)
        valid = np.isfinite(boot).all(axis=1)
        if valid.any():
            low, high = np.quantile((boot[:, 0] - boot[:, 1])[valid], [0.025, 0.975])
            row.update(low=float(low), high=float(high), half_width=float((high - low) / 2),
                       finite_share=float(valid.mean()), bootstrap_bracket_share=float(
                           np.mean(np.all((boot >= snrs[0]) & (boot <= snrs[-1]), axis=1))))
    return row


def evaluate(profiles, tier, jobs=SLOTS, *, scale=1, scenarios=SCENARIOS, draws=None):
    wide = json.loads(WIDE.read_text())
    by_id = {profile_id(p): p for p in [*profiles, wide]}
    data = collect(list(by_id.values()), tier, jobs, scale=scale, scenarios=scenarios)
    draws = draws if draws is not None else {"screen": 0, "confirm": 1500, "audit": 5000, "final": 10000}[tier]
    return {profile_id(p): {s: summarize(data[(profile_id(p), s)], data[(profile_id(wide), s)], s, draws)
                            for s in scenarios} for p in profiles}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("tier", choices=TIERS)
    parser.add_argument("tables", nargs="+", type=Path)
    parser.add_argument("--jobs", type=int, choices=range(1, SLOTS + 1), default=SLOTS)
    parser.add_argument("--scale", type=float, default=1)
    parser.add_argument("--scenario", choices=SCENARIOS, action="append")
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    if not 1 <= args.scale <= 2.5:
        parser.error("--scale must be between 1 and 2.5")
    profiles = [json.loads(path.read_text()) for path in args.tables]
    result = evaluate(profiles, args.tier, args.jobs, scale=args.scale,
                      scenarios=args.scenario or SCENARIOS)
    if args.output:
        atomic_json(args.output, result)
    print(json.dumps(result, indent=2, allow_nan=False), flush=True)


if __name__ == "__main__":
    main()
