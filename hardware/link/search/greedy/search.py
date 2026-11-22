#!/usr/bin/env python3
"""Run deterministic marginal-greedy receiver width search and local descent."""
import argparse
from itertools import combinations, product
import json
import multiprocessing as mp
from pathlib import Path
import platform
import socket
import sys
from time import perf_counter
from typing import NamedTuple

LINK_DIR = Path(__file__).resolve().parents[2]
ROOT = LINK_DIR.parents[1]
sys.path[:0] = [str(LINK_DIR / "cost"), str(LINK_DIR / "noise")]

from link_noise_model import PARAMS_JSON, evaluate_noise_model
from link_structural_cost import estimate_structural_area

WIDE = json.loads((LINK_DIR / "widths/wide_f1.json").read_text())
NOISE_PARAMS = json.loads(PARAMS_JSON.read_text())
BUDGETS = (0.18, 0.23, 0.28)
SCENARIOS = ("awgn_9600", "qs_2_7", "qs_2_7p5")
QS_LIMIT = 0.4
POWER_CENTER = WIDE["agc"]["targetPower"]
AGC_ACC_NODES = ("agc.acc", "agc.threshLo", "agc.threshHi")
VIT_RANGES = {
    "q": (2, 13),
    "shift": (-52, 52),
    "branchWidth": (1, 53),
    "metricWidth": (2, 40),
    "depth": (1, WIDE["vit"]["depth"]),
}
KEEP = 6
STEP_PAIRS = tuple(product((-1, 1), repeat=2))


class Value(NamedTuple):
    area: float
    losses: tuple[float, float, float] | None
    feasible: bool = False


class Space:
    def __init__(self, power_ticks_per_octave, power_octaves):
        self.power_ticks_per_octave = power_ticks_per_octave
        power_ticks = power_ticks_per_octave * power_octaves
        self.nodes = {}
        self.names = []
        self.ranges = []
        self.wide = []
        for name, (width, fraction) in WIDE["nodes"].items():
            integer_index = self.add(name + ".I", (-52, 52), width - fraction - 1)
            if name in AGC_ACC_NODES[1:]:
                fraction_index = self.nodes[AGC_ACC_NODES[0]][1]
            else:
                label = "/".join(AGC_ACC_NODES) if name == AGC_ACC_NODES[0] else name
                fraction_index = self.add(label + ".F", (0, 52), fraction)
            self.nodes[name] = (integer_index, fraction_index)
        self.vit = {
            name: self.add("vit." + name, limits, WIDE["vit"][name])
            for name, limits in VIT_RANGES.items()
        }
        self.power = self.add("agc.targetPower", (-power_ticks, power_ticks), 0)
        self.wide = tuple(self.wide)

    def add(self, name, limits, wide):
        index = len(self.names)
        self.names.append(name)
        self.ranges.append(limits)
        self.wide.append(wide)
        return index

    def width_table(self, key, name="greedy"):
        return {
            "name": name,
            "description": "Receiver width table selected by marginal greedy and local descent",
            "agc": {
                **WIDE["agc"],
                "targetPower": POWER_CENTER * 2 ** (key[self.power] / self.power_ticks_per_octave),
            },
            "vit": {**WIDE["vit"], **{name: key[index] for name, index in self.vit.items()}},
            "nodes": {
                name: [1 + key[i] + key[f], key[f]]
                for name, (i, f) in self.nodes.items()
            },
        }

    def neighbors(self, key, pairs=False):
        # Validate the final table so two-coordinate changes can preserve W.
        n = len(key)
        if pairs:
            moves = (((i, di), (j, dj)) for i, j in combinations(range(n), 2) for di, dj in STEP_PAIRS)
        else:
            moves = (((i, delta),) for i in range(n) for delta in (-1, 1))
        for move in moves:
            candidate = list(key)
            for index, delta in move:
                candidate[index] += delta
            if not all(self.ranges[i][0] <= candidate[i] <= self.ranges[i][1] for i, _ in move):
                continue
            if all(1 <= 1 + candidate[i] + candidate[f] <= 53 for i, f in self.nodes.values()):
                yield tuple(candidate)

    def bounds_hit(self, key):
        return [
            f"{name}={value}"
            for name, value, (low, high) in zip(self.names, key, self.ranges)
            if value in (low, high)
        ] + [
            f"{name}.W={1 + key[i] + key[f]}"
            for name, (i, f) in self.nodes.items()
            if 1 + key[i] + key[f] in (1, 53)
        ]


def init_worker(space):
    global WORKER_SPACE
    WORKER_SPACE = space


def evaluate(task):
    key, cached_area, area_cutoff = task
    table = WORKER_SPACE.width_table(key)
    area = cached_area
    if area is None:
        area = estimate_structural_area(table, include_sensitivity=False)["total_area"]
    if area > area_cutoff:
        return Value(area, None)
    noise = evaluate_noise_model(table)
    losses = tuple(noise["scenarios"][scenario]["total_loss_db"] for scenario in SCENARIOS)
    return Value(area, losses, noise["feasible"])


def failures(value, budget):
    return [
        label for label, failed in zip(
            ("model_feasibility", *SCENARIOS),
            (
                not value.feasible,
                value.losses[0] > budget,
                value.losses[1] >= QS_LIMIT,
                value.losses[2] >= QS_LIMIT,
            ),
        )
        if failed
    ]


def utilization(losses, budget):
    return (losses[0] / budget, losses[1] / QS_LIMIT, losses[2] / QS_LIMIT)


def local_rank(value, budget):
    used = utilization(value.losses, budget)
    return value.area, max(used), sum(used)


def marginal_rank(value, current, budget):
    increases = [
        (after - before) / limit
        for after, before, limit in zip(value.losses, current.losses, (budget, QS_LIMIT, QS_LIMIT))
    ]
    penalty = max(0.0, *increases)
    saving = current.area - value.area
    # Any move with no loss increase outranks moves spending the budget.
    return penalty == 0.0, saving / penalty if penalty else saving, saving


def validated_boundaries(table):
    boundaries = {}
    for path, limits in NOISE_PARAMS.get("validated_scalar_ranges", {}).items():
        section, key = path.split(".")
        actual = table[section][key]
        if actual in limits:
            boundaries[path] = {"value": actual, "range": limits}
    for node, dimensions in NOISE_PARAMS.get("validated_node_ranges", {}).items():
        width, fraction = table["nodes"][node]
        for dimension, actual in (("W", width), ("F", fraction), ("I", width - fraction - 1)):
            limits = dimensions[dimension]
            if actual in limits:
                boundaries[f"{node}.{dimension}"] = {"value": actual, "range": limits}
    return boundaries


class Search:
    def __init__(self, space, pool):
        self.space = space
        self.pool = pool
        self.cache = {}
        self.best = {budget: [] for budget in BUDGETS}
        self.stats = {"area_calls": 0, "noise_calls": 0, "cache_hits": 0, "details_calls_per_model": 0}
        self.trace = []

    def inspect(self, keys, area_cutoff=float("inf")):
        keys = list(keys)
        tasks = []
        for key in keys:
            cached = self.cache.get(key)
            if cached is None:
                tasks.append((key, None, area_cutoff))
            elif cached.losses is None and cached.area <= area_cutoff:
                tasks.append((key, cached.area, area_cutoff))
            else:
                self.stats["cache_hits"] += 1
        self.stats["area_calls"] += sum(area is None for _, area, _ in tasks)
        for (key, _, _), value in zip(tasks, self.pool.map(evaluate, tasks, chunksize=16)):
            self.cache[key] = value
            if value.losses is None:
                continue
            self.stats["noise_calls"] += 1
            for budget, best in self.best.items():
                if len(best) == KEEP and value.area > best[-1][0][0]:
                    continue
                if not failures(value, budget):
                    best.append((local_rank(value, budget), key))
                    # Keep the earliest observation when both objective and
                    # loss tie so equivalent tables do not restart descent.
                    best.sort(key=lambda entry: entry[0])
                    del best[KEEP:]
        return [(key, self.cache[key]) for key in keys]

    def accept(self, phase, budget, before, after):
        value = self.cache[after]
        self.trace.append({
            "phase": phase,
            "awgn_budget_db": budget,
            "moves": {
                name: [old, new]
                for name, old, new in zip(self.space.names, before, after)
                if old != new
            },
            "total_area_um2": value.area,
            "loss_db": dict(zip(SCENARIOS, value.losses)),
        })

    def marginal_descent(self, budget):
        key = self.space.wide
        current = self.cache[key]
        while True:
            neighbors = self.inspect(self.space.neighbors(key), self.area_cutoff(budget, current.area))
            candidates = [
                (marginal_rank(value, current, budget), trial)
                for trial, value in neighbors
                if value.area < current.area and not failures(value, budget)
            ]
            if not candidates:
                return key
            _, trial = max(candidates)
            self.accept("marginal", budget, key, trial)
            key, current = trial, self.cache[trial]

    def area_cutoff(self, budget, current_area):
        best = self.best[budget]
        return max(current_area, best[-1][0][0]) if len(best) == KEEP else float("inf")

    def best_local_neighbor(self, budget, key, pairs):
        rank = local_rank(self.cache[key], budget)
        keys = self.space.neighbors(key, pairs=pairs)
        if not pairs:
            neighbors = self.inspect(keys, self.area_cutoff(budget, rank[0]))
            return min(
                ((local_rank(value, budget), trial) for trial, value in neighbors
                 if value.area <= rank[0] and not failures(value, budget)),
                default=(rank, key),
            )

        # Check the largest savings first. Every untested table above both
        # cutoffs loses on area regardless of its predicted noise.
        ordered = sorted((value.area, trial) for trial, value in self.inspect(keys, -float("inf")))
        best = (rank, key)
        batch_size = 256
        for start in range(0, len(ordered), batch_size):
            cutoff = self.area_cutoff(budget, best[0][0])
            if ordered[start][0] > cutoff:
                break
            batch = [trial for area, trial in ordered[start:start + batch_size] if area <= cutoff]
            for trial, value in self.inspect(batch, cutoff):
                if value.area <= best[0][0] and not failures(value, budget):
                    best = min(best, (local_rank(value, budget), trial))
        return best

    def local_descent(self, budget, key):
        steps = 0
        while True:
            rank = local_rank(self.cache[key], budget)
            for pairs in (False, True):
                neighbor_rank, trial = self.best_local_neighbor(budget, key, pairs)
                if neighbor_rank < rank:
                    self.accept("pair" if pairs else "single", budget, key, trial)
                    key = trial
                    steps += 1
                    if steps % 20 == 0:
                        print(f"{budget:.2f} dB local step {steps}: "
                              f"{self.cache[key].area:.2f} um^2", flush=True)
                    break
            else:
                return key

    def details(self, key, budget, name):
        table = self.space.width_table(key, name)
        area = estimate_structural_area(table, include_sensitivity=False)
        noise = evaluate_noise_model(table)
        self.stats["details_calls_per_model"] += 1
        value = self.cache[key]
        assert value.area == area["total_area"]
        assert value.losses == tuple(noise["scenarios"][s]["total_loss_db"] for s in SCENARIOS)
        assert value.feasible == noise["feasible"] and not failures(value, budget)
        decision_equalities = {}
        for node, bounds in NOISE_PARAMS["decision_bounds"].items():
            width, fraction = table["nodes"][node]
            equalities = [
                quantity for quantity, actual in (("I", width - 1 - fraction), ("F", fraction))
                if actual == bounds[f"min_{quantity}"]
            ]
            if equalities:
                decision_equalities[node] = equalities
        return {
            "table": table,
            "area": area,
            "noise": noise,
            "constraints": {
                "slack_db": {
                    scenario: round(limit - loss, 5)
                    for scenario, limit, loss in zip(SCENARIOS, (budget, QS_LIMIT, QS_LIMIT), value.losses)
                },
                "decision_bound_equalities": decision_equalities,
                "branch_at_bound": table["vit"]["branchWidth"] == noise["vit_branch_width_exact"],
                "metric_at_bound": table["vit"]["metricWidth"] == noise["vit_metric_width_bound"],
                "domain_boundaries": self.space.bounds_hit(key),
                "validated_boundaries": validated_boundaries(table),
            },
        }

    def lower_area_single_steps(self, key, budget):
        area = self.cache[key].area
        probes = []
        for trial, value in self.inspect(self.space.neighbors(key), area):
            if value.area >= area:
                continue
            index = next(i for i, (a, b) in enumerate(zip(key, trial)) if a != b)
            probes.append({
                "coordinate": self.space.names[index],
                "delta": trial[index] - key[index],
                "area_saving_um2": round(area - value.area, 2),
                "loss_db": dict(zip(SCENARIOS, value.losses)),
                "rejections": failures(value, budget),
            })
        return probes

    def local_rejections(self, key, budget):
        area = self.cache[key].area
        summary = {}
        for pairs in (False, True):
            examined = self.inspect(self.space.neighbors(key, pairs=pairs), area)
            counter = {}
            for _, value in examined:
                if value.area < area:
                    reason = ", ".join(failures(value, budget)) or "feasible"
                    counter[reason] = counter.get(reason, 0) + 1
            summary["pair" if pairs else "single"] = counter
        return summary


def write_json(path, data):
    path.write_text(json.dumps(data, indent=2) + "\n")


def main():
    global QS_LIMIT
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--processes", type=int, choices=range(2, 7), default=6,
                        help="Total processes including the coordinator (default: 6)")
    parser.add_argument("--qs-limit", type=float, default=QS_LIMIT,
                        help=f"Strict QS loss limit in dB (default: {QS_LIMIT:g})")
    parser.add_argument("--power-ticks-per-octave", type=int, default=16)
    parser.add_argument("--power-octaves", type=int, default=6)
    parser.add_argument("--output", type=Path, default=ROOT / "results/link-search/greedy")
    parser.add_argument("--tables", type=Path, help="Also write the six 0.28 dB tables to this directory")
    args = parser.parse_args()
    if args.power_ticks_per_octave < 1 or args.power_octaves < 1:
        parser.error("Power grid resolution and extent must be positive")
    if args.qs_limit <= 0:
        parser.error("QS loss limit must be positive")
    QS_LIMIT = args.qs_limit
    started = perf_counter()
    args.output.mkdir(parents=True, exist_ok=True)
    space = Space(args.power_ticks_per_octave, args.power_octaves)
    with mp.get_context("fork").Pool(args.processes - 1, initializer=init_worker, initargs=(space,)) as pool:
        search = Search(space, pool)
        [(_, baseline)] = search.inspect([space.wide])
        for budget in BUDGETS:
            if failures(baseline, budget):
                raise ValueError(f"Wide table is infeasible at {budget:.2f} dB")
        print(f"Wide table: {baseline.area:.2f} um^2, losses {baseline.losses}", flush=True)

        endpoints = {}
        for budget in BUDGETS:
            greedy = search.marginal_descent(budget)
            print(f"{budget:.2f} dB marginal: {search.cache[greedy].area:.2f} um^2", flush=True)
            local = search.local_descent(budget, greedy)
            archive_best = search.best[budget][0][1]
            if archive_best != local:
                local = search.local_descent(budget, archive_best)
            endpoints[budget] = {"marginal_area_um2": search.cache[greedy].area}
            print(f"{budget:.2f} dB local: {search.cache[local].area:.2f} um^2, "
                  f"{search.stats['noise_calls']} noise calls so far", flush=True)

        # A trajectory for another budget can discover a better starting table.
        # Revisit until each archived winner has a complete local stop.
        settled = {}
        while any(settled.get(budget) != search.best[budget][0][1] for budget in BUDGETS):
            for budget in BUDGETS:
                seed = search.best[budget][0][1]
                if settled.get(budget) != seed:
                    settled[budget] = search.local_descent(budget, seed)
                    if settled[budget] != seed:
                        print(f"{budget:.2f} dB cross-budget refinement: "
                              f"{search.cache[settled[budget]].area:.2f} um^2", flush=True)

        for budget, key in settled.items():
            detail = search.details(key, budget, f"greedy_awgn_{round(100 * budget):02d}")
            detail["constraints"]["lower_area_neighbor_rejections"] = search.local_rejections(key, budget)
            detail["constraints"]["lower_area_single_steps"] = search.lower_area_single_steps(key, budget)
            endpoints[budget].update(detail)
        winners = []
        for rank, (_, key) in enumerate(search.best[BUDGETS[-1]], start=1):
            name = "greedy_best" if rank == 1 else f"greedy_rank{rank:02d}"
            winners.append(search.details(key, BUDGETS[-1], name))
        if len(winners) < KEEP:
            raise RuntimeError(f"Only {len(winners)} distinct feasible tables found")

    write_json(args.output / "trace.json", search.trace)
    write_json(args.output / "summary.json", {
        "host": socket.gethostname(),
        "python": platform.python_version(),
        "processes": args.processes,
        "noise_model_version": NOISE_PARAMS["version"],
        "qs_limit_db": QS_LIMIT,
        "wall_seconds": round(perf_counter() - started, 3),
        "effort": search.stats,
        "power_ticks_per_octave": args.power_ticks_per_octave,
        "power_octaves": args.power_octaves,
        "wide_area_um2": baseline.area,
        "wide_loss_db": dict(zip(SCENARIOS, baseline.losses)),
        "budgets": endpoints,
        "top_tables": winners,
    })
    if args.tables is not None:
        args.tables.mkdir(parents=True, exist_ok=True)
        for winner in winners:
            table = winner["table"]
            write_json(args.tables / f"{table['name']}.json", table)
    for budget, key in settled.items():
        value = search.cache[key]
        print(f"{budget:.2f} dB final: {value.area:.2f} um^2, losses {value.losses}", flush=True)
    print(search.stats, flush=True)


if __name__ == "__main__":
    main()
