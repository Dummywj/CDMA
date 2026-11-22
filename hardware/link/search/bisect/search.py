#!/usr/bin/env python3
"""Search receiver formats by repeated coordinate bisection under loss caps."""

import argparse
from concurrent.futures import ProcessPoolExecutor, as_completed
from dataclasses import dataclass
from itertools import product
import hashlib
import json
import math
import os
from pathlib import Path
import random
import socket
import sys
import time

LINK = Path(__file__).resolve().parents[2]
ROOT = LINK.parents[1]
sys.path[:0] = [str(LINK / name) for name in ("cost", "noise", "scripts")]

from gen_width_pkg import generate_svh
from link_noise_model import evaluate_noise_model, NOISE_DIR, PARAMS_JSON
from link_structural_cost import estimate_structural_area, STRUCTURAL_MODEL_JSON

WIDE = json.loads((LINK / "widths/wide_f1.json").read_text())
PARAMS = json.loads(PARAMS_JSON.read_text())
NODES = tuple(WIDE["nodes"])
VIT_KEYS = ("q", "shift", "branchWidth", "metricWidth", "depth")
Q, SHIFT, BRANCH, METRIC, DEPTH, POWER = range(2 * len(NODES), 2 * len(NODES) + 6)
SCENARIOS = ("awgn_9600", "qs_2_7", "qs_2_7p5")
BUDGETS = (0.18, 0.23, 0.28)
POWER_STEPS_PER_OCTAVE = 128
THRESHOLDS = ("agc.threshLo", "agc.threshHi")
FORMAT_LIMITS = {"W": (1, 53), "I": (-52, 52), "F": (0, 52)}


@dataclass(frozen=True)
class Coordinate:
    name: str
    indices: tuple[int, ...]
    low: int
    high: int

    def bounds(self, key):
        low, high = self.low, self.high
        for index in self.indices:
            if index >= Q:
                continue
            limits = PARAMS["validated_node_ranges"].get(NODES[index // 2], FORMAT_LIMITS)
            dimension = index % 2
            other = key[index + (1 if dimension == 0 else -1)]
            field = "F" if dimension else "I"
            low = max(low, limits[field][0], limits["W"][0] - other - 1)
            high = min(high, limits[field][1], limits["W"][1] - other - 1)
        return low, high

    def set(self, key, value):
        candidate = list(key)
        for index in self.indices:
            candidate[index] = value
        return tuple(candidate)


def coordinates():
    result = []
    for node_index, node in enumerate(NODES):
        i_index = 2 * node_index
        result.append(Coordinate(f"{node}.I", (i_index,), -52, 52))
        if node in THRESHOLDS:
            continue
        linked = (node, *THRESHOLDS) if node == "agc.acc" else (node,)
        indices = tuple(2 * NODES.index(field) + 1 for field in linked)
        result.append(Coordinate(f"{node}.F", indices, 0, 52))
    scalar_ranges = PARAMS["validated_scalar_ranges"]
    for index, field in zip(range(Q, POWER), VIT_KEYS):
        name = f"vit.{field}"
        result.append(Coordinate(name, (index,), *scalar_ranges[name]))
    low, high = scalar_ranges["agc.targetPower"]
    result.append(Coordinate(
        "agc.targetPower", (POWER,),
        math.ceil(POWER_STEPS_PER_OCTAVE * math.log2(low)),
        math.floor(POWER_STEPS_PER_OCTAVE * math.log2(high)),
    ))
    return tuple(result)


COORDS = coordinates()
BY_NAME = {coord.name: coord for coord in COORDS}
WIDTH_COORDS = tuple(coord for coord in COORDS if coord.indices[0] < Q)
FRACTION_GROUPS = (
    ("mf.product", "mf.acc"),
    ("mf.out", "finger.input", "finger.despread"),
    ("finger.despread", "pilot.acc", "rake.acc"),
    ("pilot.sym", "pilot.maAcc"),
    ("rake.weighted", "rake.mrc", "rake.repAcc", "rake.soft"),
)


def encode(table):
    key = []
    for node in NODES:
        width, fraction = table["nodes"][node]
        key.extend((width - fraction - 1, fraction))
    key.extend(table["vit"][field] for field in VIT_KEYS)
    key.append(round(POWER_STEPS_PER_OCTAVE * math.log2(table["agc"]["targetPower"])))
    return tuple(key)


def decode(key, name="bisect"):
    return {
        "name": name,
        "description": "Receiver width table from coordinate bisection",
        "agc": {**WIDE["agc"], "targetPower": 2 ** (key[POWER] / POWER_STEPS_PER_OCTAVE)},
        "vit": {**WIDE["vit"], **dict(zip(VIT_KEYS, key[Q:POWER]))},
        "nodes": {
            node: [key[2 * i] + key[2 * i + 1] + 1, key[2 * i + 1]]
            for i, node in enumerate(NODES)
        },
    }


WIDE_KEY = encode(WIDE)


@dataclass(frozen=True)
class Evaluation:
    feasible: bool
    loss: tuple[float, ...]
    area: float
    warnings: tuple[str, ...] = ()

    def within(self, caps):
        return (self.feasible and self.loss[0] <= caps[0]
                and self.loss[1] <= caps[1] and self.loss[2] <= caps[2])


def caps_for(budget, qs_limit=0.4):
    # Model returns losses rounded to five decimal places.
    qs_cap = qs_limit - 0.00001
    return (budget, qs_cap, qs_cap)


class Search:
    def __init__(self, budget, qs_limit=0.4):
        self.qs_limit = qs_limit
        self.caps = caps_for(budget, qs_limit)
        self.cache = {}
        self.area_cache = {}
        self.cache_hits = 0
        self.area_calls = 0

    def area(self, key):
        if key not in self.area_cache:
            self.area_cache[key] = estimate_structural_area(
                decode(key), include_sensitivity=False)["total_area"]
            self.area_calls += 1
        return self.area_cache[key]

    def evaluate(self, key):
        if key in self.cache:
            self.cache_hits += 1
            return self.cache[key]
        table = decode(key)
        noise = evaluate_noise_model(table)
        loss = tuple(noise["scenarios"][scenario]["total_loss_db"] for scenario in SCENARIOS)
        area = math.inf
        if noise["feasible"] and all(math.isfinite(value) for value in loss):
            area = self.area(key)
        result = Evaluation(noise["feasible"], loss, area, tuple(noise.get("warnings", ())))
        self.cache[key] = result
        return result

    def rank(self, key):
        row = self.evaluate(key)
        width_sum = sum(key[:Q]) + sum(key[i] for i in (Q, BRANCH, METRIC, DEPTH))
        return (row.area, width_sum, max(row.loss), row.loss, key)

    def accept(self, current, candidates, caps, screen_area=False):
        best = current
        best_rank = self.rank(current)
        for candidate in candidates:
            if candidate == current or (screen_area and self.area(candidate) > best_rank[0]):
                continue
            if self.evaluate(candidate).within(caps):
                rank = self.rank(candidate)
                if rank < best_rank:
                    best, best_rank = candidate, rank
        return best

    def bisect(self, key, coord, caps):
        """Probe the low end and bisect toward a feasible high end."""
        low, _ = coord.bounds(key)
        high = key[coord.indices[0]]
        return self.bisect_interval(key, low, high, lambda value: coord.set(key, value), caps)

    def bisect_interval(self, key, low, high, candidate, caps):
        if high <= low or not self.evaluate(key).within(caps):
            return key
        floor = candidate(low)
        if self.evaluate(floor).within(caps):
            return self.accept(key, (floor,), caps)
        candidates = []
        while high - low > 1:
            middle = (high + low) // 2
            trial = candidate(middle)
            if self.evaluate(trial).within(caps):
                high = middle
                candidates.append(trial)
            else:
                low = middle
        return self.accept(key, candidates, caps)

    def coupled_fractions(self, key):
        for nodes in FRACTION_GROUPS:
            coords = [BY_NAME[f"{node}.F"] for node in nodes]
            values = [key[coord.indices[0]] for coord in coords]
            low = max(coord.bounds(key)[0] - value for coord, value in zip(coords, values))

            def shifted(delta):
                trial = key
                for coord, value in zip(coords, values):
                    trial = coord.set(trial, value + delta)
                return trial

            key = self.bisect_interval(key, low, 0, shifted, self.caps)
        return key

    def vit_key(self, key, q, shift):
        """Use exact model lower bounds for branch and path widths."""
        metric_bounds = PARAMS["calibration"].get("vit_metric_width_observed", {})
        theoretical = (18 * ((1 << q) - 1)).bit_length()
        metric = metric_bounds.get(f"q{q}_s{shift}", 0) or theoretical
        return key[:Q] + (q, shift, q + 1, metric) + key[DEPTH:]

    def vit(self, key, caps):
        """Bisect q along fixed-shift slices, with exact branch and metric bounds."""
        shifts = BY_NAME["vit.shift"]
        q_coord = BY_NAME["vit.q"]
        shift_options = range(max(shifts.low, key[SHIFT] - 2), min(shifts.high, key[SHIFT] + 2) + 1)
        candidates = []
        for shift in shift_options:
            # An empirical-width cell can be feasible even when a remote upper
            # q is incompatible with the model, so use several upper anchors.
            anchors = sorted({key[Q], min(8, q_coord.high), q_coord.high})
            for high in anchors:
                upper = self.vit_key(key, high, shift)
                if not self.evaluate(upper).within(caps):
                    continue
                candidates.append(upper)
                low = q_coord.low - 1
                while high - low > 1:
                    middle = (high + low) // 2
                    trial = self.vit_key(key, middle, shift)
                    if self.evaluate(trial).within(caps):
                        high = middle
                        candidates.append(trial)
                    else:
                        low = middle
                break
        return self.accept(key, candidates, caps)

    def power(self, key, caps):
        """Retune gain on the sampled grid, locating each feasible edge by bisection."""
        coord = BY_NAME["agc.targetPower"]
        value = key[POWER]
        samples = sorted({coord.low, coord.high, value, *range(coord.low, coord.high, 64),
                          *range(max(coord.low, value - 32), min(coord.high, value + 32) + 1, 4)})
        trials = {sample: coord.set(key, sample) for sample in samples}
        for first, second in zip(samples, samples[1:]):
            low, high = first, second
            low_ok = self.evaluate(trials[low]).within(caps)
            high_ok = self.evaluate(trials[high]).within(caps)
            if low_ok == high_ok:
                continue
            while high - low > 1:
                middle = (high + low) // 2
                trial = coord.set(key, middle)
                trials[middle] = trial
                if self.evaluate(trial).within(caps) == low_ok:
                    low = middle
                else:
                    high = middle
        return self.accept(key, trials.values(), caps)

    def sweep(self, key, order, allowances):
        for coord in order:
            portion = allowances.get(coord.name)
            caps = self.caps
            if portion is not None and portion < 1.0:
                caps = tuple(used + portion * (limit - used)
                             for used, limit in zip(self.evaluate(key).loss, self.caps))
            key = self.bisect(key, coord, caps)
        return key

    def audit(self, key):
        """Audit discrete slices where monotone bisection can skip feasible islands."""
        for coord in (*WIDTH_COORDS, BY_NAME["vit.depth"], BY_NAME["agc.targetPower"]):
            low, high = coord.bounds(key)
            candidates = (coord.set(key, value) for value in range(low, high + 1))
            key = self.accept(key, candidates, self.caps, screen_area=True)
        qs = BY_NAME["vit.q"]
        shifts = BY_NAME["vit.shift"]
        candidates = (
            self.vit_key(key, q, shift)
            for q in range(qs.low, qs.high + 1)
            for shift in range(shifts.low, shifts.high + 1)
        )
        return self.accept(key, candidates, self.caps, screen_area=True)

    def top(self, count):
        return sorted(
            (key for key, row in self.cache.items() if row.within(self.caps)),
            key=self.rank,
        )[:count]


def initial_tables(search):
    """Provide several feasible starts even if the calibrated domain excludes wide_f1."""
    yield WIDE_KEY
    # Leave downstream formats wide and sweep only measured nonlinear settings.
    for power, adc_fraction, coef_fraction, q, shift in product(
        (-32, 0, 32), (4, 5, 6), (6, 7), (4, 5, 6, 7, 8), (8, 9, 10, 11),
    ):
        key = BY_NAME["agc.targetPower"].set(WIDE_KEY, power)
        key = BY_NAME["adc.out.I"].set(key, 1)
        key = BY_NAME["adc.out.F"].set(key, adc_fraction)
        key = BY_NAME["mf.coef.I"].set(key, 0)
        key = BY_NAME["mf.coef.F"].set(key, coef_fraction)
        yield search.vit_key(key, q, shift)


def allocated_order(search, key, rng, index):
    """Vary both coordinate order and the share of residual slack assigned to depth."""
    depth = BY_NAME["vit.depth"]
    depth_first = (index % 5) != 4
    depth_portion = (1.0, 0.85, 0.6, 0.35, 1.0)[index % 5]
    rest = list(WIDTH_COORDS)
    rng.shuffle(rest)
    if index % 3 == 0:
        # Prioritise memory and arithmetic widths that contribute the most area.
        baseline = estimate_structural_area(decode(key), include_sensitivity=True)["node_sensitivity"]
        search.area_calls += 1
        rest.sort(key=lambda coord: -baseline[coord.name[:-2]]["dTotal_dW"])
    order = [depth, *rest] if depth_first else [*rest, depth]
    allowances = {depth.name: depth_portion}
    if index % 2:
        allowances.update({coord.name: rng.uniform(0.3, 0.85) for coord in rest})
    return order, allowances


def run_group(budget, indices, seed, qs_limit=0.4):
    started = time.monotonic()
    search = Search(budget, qs_limit)
    starts = [key for key in initial_tables(search) if search.evaluate(key).within(search.caps)]
    if not starts:
        raise RuntimeError(f"No feasible initial table at AWGN budget {budget:.2f} dB")
    starts.sort(key=lambda key: (max(search.evaluate(key).loss), search.rank(key)))
    progress = []
    for index in indices:
        rng = random.Random(seed + 1009 * index + round(100 * budget))
        key = starts[0] if index % 5 == 0 else rng.choice(starts)
        key = search.vit(key, search.caps) if index % 5 == 4 else key
        order, allowances = allocated_order(search, key, rng, index)
        key = search.sweep(key, order, allowances)
        while True:
            before = key
            key = search.power(key, search.caps)
            key = search.vit(key, search.caps)
            key = search.coupled_fractions(key)
            key = search.sweep(key, order, {})
            if key == before:
                break
        progress.append({"restart": index, "area": search.evaluate(key).area,
                         "loss_db": search.evaluate(key).loss})
    return {
        "budget": budget, "progress": progress, "pid": os.getpid(),
        "model_calls": len(search.cache), "area_calls": search.area_calls,
        "cache_hits": search.cache_hits, "wall_seconds": time.monotonic() - started,
        "keys": search.top(24),
    }


def best_from_groups(groups, budget, earlier_winners, qs_limit=0.4):
    search = Search(budget, qs_limit)
    seeds = dict.fromkeys(key for group in groups for key in group["keys"])
    seeds.update(dict.fromkeys(earlier_winners))
    for key in seeds:
        search.evaluate(key)
    key = search.top(1)[0]
    audit_rounds = 0
    while True:
        before = key
        key = search.audit(key)
        key = search.coupled_fractions(key)
        audit_rounds += 1
        if key == before:
            break
    return search, audit_rounds


def binding(search, key):
    """Show each one-coordinate narrowing that crosses a model bound."""
    blocked = {}
    for coord in COORDS:
        if coord.indices == (POWER,) or key[coord.indices[0]] <= coord.bounds(key)[0]:
            continue
        trial = coord.set(key, key[coord.indices[0]] - 1)
        result = search.evaluate(trial)
        reasons = []
        if not result.feasible:
            reasons.extend(result.warnings or ("feasible=False",))
        reasons.extend(scenario for scenario, loss, cap in zip(SCENARIOS, result.loss, search.caps)
                       if loss > cap)
        if reasons:
            blocked[coord.name] = reasons
    return blocked


def edge_coordinates(key):
    table = decode(key)
    flags = {}
    for node, limits in PARAMS["validated_node_ranges"].items():
        width, fraction = table["nodes"][node]
        for field, value in zip(("W", "F", "I"), (width, fraction, width - fraction - 1)):
            if value in limits[field]:
                flags[f"{node}.{field}"] = value
    for coord in COORDS[len(WIDTH_COORDS):]:
        scope, field = coord.name.split(".")
        value = table[scope][field]
        if value in PARAMS["validated_scalar_ranges"][coord.name]:
            flags[coord.name] = value
    return flags


def write_json(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_suffix(".tmp")
    temporary.write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n")
    temporary.replace(path)


def output_table(search, key, name):
    table = decode(key, name)
    generate_svh(table)
    noise = evaluate_noise_model(table)
    area = estimate_structural_area(table, include_sensitivity=False)
    search.area_calls += 1
    return {
        "table": table, "area": area, "noise": noise,
        "slack_db": {
            scenario: round(limit - noise["scenarios"][scenario]["total_loss_db"], 5)
            for scenario, limit in zip(SCENARIOS, (search.caps[0], search.qs_limit, search.qs_limit))
        },
        "narrowing_blocked_by": binding(search, key),
        "range_endpoints": edge_coordinates(key),
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--seed", type=int, default=20261121)
    parser.add_argument("--restarts", type=int, default=25, help="Restarts per budget")
    parser.add_argument("--qs-limit", type=float, default=0.4,
                        help="Predicted loss cap for both quasi-static Rayleigh scenarios (dB)")
    parser.add_argument("--processes", type=int, choices=range(1, 7), default=6,
                        help="Process limit including the main process")
    parser.add_argument("--output", type=Path, default=ROOT / "results/link-search/bisect")
    parser.add_argument("--width-output", type=Path,
                        help="Also write the six ranked 0.28 dB tables into this directory")
    args = parser.parse_args()
    if args.restarts < 1:
        parser.error("--restarts must be positive")
    if args.qs_limit <= 0:
        parser.error("--qs-limit must be positive")

    started = time.monotonic()
    group_count = min(5, args.restarts)
    jobs = [(budget, range(i, args.restarts, group_count), args.seed, args.qs_limit)
            for budget in BUDGETS for i in range(group_count)]
    groups = []
    if args.processes == 1:
        groups = [run_group(*job) for job in jobs]
    else:
        with ProcessPoolExecutor(max_workers=args.processes - 1) as pool:
            futures = [pool.submit(run_group, *job) for job in jobs]
            for future in as_completed(futures):
                group = future.result()
                groups.append(group)
                print(f"AWGN {group['budget']:.2f}: restarts "
                      f"{[row['restart'] for row in group['progress']]}, "
                      f"best {min(row['area'] for row in group['progress']):,.2f} um²", flush=True)

    groups.sort(key=lambda group: (group["budget"], group["progress"][0]["restart"]))
    write_json(args.output / "restarts.json", groups)
    summary = {"host": socket.gethostname(), "python": sys.version.split()[0],
               "process_limit": args.processes, "worker_pids": sorted({g["pid"] for g in groups}),
               "seed": args.seed, "restarts_per_budget": args.restarts,
               "qs_limit_db": args.qs_limit, "curve": [],
               "model_sha256": {
                   path.name: hashlib.sha256(path.read_bytes()).hexdigest()
                   for path in (NOISE_DIR / "link_noise_model.py", PARAMS_JSON,
                                STRUCTURAL_MODEL_JSON, LINK / "cost/structural_inventory.py")
               }}
    earlier_winners = []
    for budget in BUDGETS:
        # Include the already-audited optimum for the tighter budget.
        search, rounds = best_from_groups(groups, budget, earlier_winners, args.qs_limit)
        earlier_winners.append(search.top(1)[0])
        count = 6 if budget == BUDGETS[-1] else 1
        entries = []
        for index, key in enumerate(search.top(count), 1):
            name = "bisect_best" if index == 1 else f"bisect_rank_{index:02d}"
            entry = output_table(search, key, name)
            entries.append(entry)
        if len(entries) != count:
            raise RuntimeError(f"Expected {count} distinct feasible tables at budget {budget}")
        write_json(args.output / f"awgn_{budget:.2f}.json", entries)
        if count == 6 and args.width_output:
            for entry in entries:
                table = entry["table"]
                write_json(args.width_output / (table["name"] + ".json"), table)
        current_groups = [group for group in groups if group["budget"] == budget]
        summary["curve"].append({
            "budget_db": budget, "area_um2": entries[0]["area"]["total_area"],
            "loss_db": {scenario: row["total_loss_db"]
                        for scenario, row in entries[0]["noise"]["scenarios"].items()},
            "audit_rounds": rounds, "search_wall_seconds_sum": sum(
                group["wall_seconds"] for group in current_groups),
            "noise_model_calls": sum(group["model_calls"] for group in current_groups)
                                 + len(search.cache) + count,
            "area_model_calls": sum(group["area_calls"] for group in current_groups) + search.area_calls,
            "cache_hits": sum(group["cache_hits"] for group in current_groups) + search.cache_hits,
        })
    summary["wall_seconds"] = time.monotonic() - started
    write_json(args.output / "summary.json", summary)
    print(json.dumps(summary, indent=2))


if __name__ == "__main__":
    main()
