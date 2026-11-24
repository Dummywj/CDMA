#!/usr/bin/env python3
"""Optimize receiver area using staged, three-scenario MATLAB BER measurements."""

import argparse
from collections import Counter
from copy import deepcopy
import fcntl
import json
import math
from pathlib import Path
import random
import sys
import time

from exact_moves import exact_moves
from measure import BASE, FINAL, OUT, ROOT, SCENARIOS, SEARCH_OFFSET, WIDE
from measure import evaluate, items, stats, table_key, write_json

LINK = ROOT / "hardware/link"
sys.path[:0] = [str(LINK / "cost"), str(LINK / "noise"), str(LINK / "scripts")]
from gen_width_pkg import generate_svh
from link_noise_model import evaluate_noise_model
from link_structural_cost import estimate_structural_area

LOG = OUT / "extreme_log.jsonl"
EPSILON = .01
LIMIT = .40
AGC_SHARED = ("agc.acc", "agc.threshLo", "agc.threshHi")
SCHEMA = json.loads(WIDE.read_text())


def cost(table):
    return estimate_structural_area(table, include_sensitivity=False)["total_area"]


def change(table, edits):
    candidate = deepcopy(table)
    for name, value in edits.items():
        if name in candidate["nodes"]:
            candidate["nodes"][name] = list(value)
        else:
            group, key = name.split(".")
            candidate[group][key] = value
    return candidate


def valid_width_table(table):
    if table.keys() != SCHEMA.keys() or table["nodes"].keys() != SCHEMA["nodes"].keys():
        return False
    if any(len(wf) != 2 or any(type(value) is not int for value in wf)
           or not (2 <= wf[0] <= 53 and 0 <= wf[1] <= 52) for wf in table["nodes"].values()):
        return False
    agc = table["agc"]
    if agc.keys() != SCHEMA["agc"].keys() or not .5 <= agc["targetPower"] <= 2.:
        return False
    if any(agc[key] != base for key, base in SCHEMA["agc"].items() if key != "targetPower"):
        return False
    vit = table["vit"]
    if vit.keys() != SCHEMA["vit"].keys():
        return False
    required = ("q", "shift", "branchWidth", "metricWidth", "depth")
    if any(type(vit[key]) is not int for key in required):
        return False
    return (vit["scale"] == 1 and vit["normalization"] == "minimum"
            and 2 <= vit["q"] <= 13 and -52 <= vit["shift"] <= 52
            and vit["q"] + 1 <= vit["branchWidth"] <= 31 and 2 <= vit["metricWidth"] <= 40
            and 1 <= vit["depth"] <= 192)


def proposals(table):
    """Produce every one-bit direction and selected parameter couplings."""
    nodes = table["nodes"]
    vit = table["vit"]
    equivalent = exact_moves(table)
    if equivalent:
        yield equivalent
    for node, reductions in (("search.cohAcc", (1, 2)), ("mf.out", (1,)),
                             ("rake.acc", (1,)), ("adc.out", (1,))):
        width, fraction = nodes[node]
        for reduction in reductions:
            if width - reduction < 2:
                continue
            narrowed = {node: (width - reduction, fraction)}
            coupled = exact_moves(change(table, narrowed))
            if coupled:
                yield {**narrowed, **coupled}
    for node, (width, fraction) in nodes.items():
        if width <= 2:
            continue
        yield {node: (width - 1, fraction)}
        if fraction and node not in AGC_SHARED:
            yield {node: (width - 1, fraction - 1)}
    if nodes["agc.acc"][1] and min(nodes[node][0] for node in AGC_SHARED) > 2:
        yield {node: (nodes[node][0] - 1, nodes[node][1] - 1) for node in AGC_SHARED}
    for depth in range(max(16, vit["depth"] - 6), vit["depth"]):
        yield {"vit.depth": depth}
    for metric in range(max(3, vit["metricWidth"] - 2), vit["metricWidth"]):
        for shift in range(vit["shift"] - 1, vit["shift"] + 2):
            yield {"vit.metricWidth": metric, "vit.shift": shift}
    for q in range(max(2, vit["q"] - 2), vit["q"]):
        for shift in range(7, 11):
            for metric in range(q + 1, min(q + 3, vit["metricWidth"]) + 1):
                yield {"vit.q": q, "vit.shift": shift, "vit.branchWidth": q + 1,
                       "vit.metricWidth": metric}
    for shift in range(vit["shift"] - 1, vit["shift"] + 2):
        yield {"vit.shift": shift, "vit.branchWidth": vit["q"] + 1}
    for group in [
        ("pilot.sym", "pilot.maAcc", "pilot.shift"),
        ("pilot.acc", "rake.acc", "finger.despread"),
        ("mf.input", "mf.product", "mf.acc"),
        ("mf.out", "finger.input", "search.input"),
        ("rake.sym", "rake.weighted", "rake.mrc"),
        ("rake.mrc", "rake.repAcc", "rake.soft"),
        ("search.instEnergy", "search.iirDiff", "search.iirStep", "search.avgEnergy", "search.floorSum"),
        ("search.cohAcc", "search.cohScaled", "search.sq"),
        ("pilot.scaleCoef", "rake.scaleCoef"),
    ]:
        if all(nodes[key][0] > 2 and nodes[key][1] for key in group):
            yield {key: (nodes[key][0] - 1, nodes[key][1] - 1) for key in group}
    for node in ("pilot.scaleCoef", "rake.scaleCoef"):
        width, fraction = nodes[node]
        for new_fraction in range(3, min(13, fraction - 1)):
            yield {node: (width - fraction + new_fraction, new_fraction)}
    # Rail that covers all signed soft input codes at the current decoder
    # scaling. Repetition still runs through the narrower rail at low rates.
    soft_w, soft_f = nodes["rake.soft"]
    decoder_rail = max(2, soft_f + vit["q"] - vit["shift"])
    if decoder_rail < soft_w:
        yield {"rake.soft": (decoder_rail, soft_f)}
    for group in [
        {"agc.detector": (5, 2), "agc.sq": (6, 1), "finger.input": nodes["mf.out"]},
        {"pilot.scaleCoef": (9, 8), "rake.scaleCoef": (10, 8)},
        {"pilot.scaleCoef": (7, 6), "rake.scaleCoef": (8, 6)},
        {"search.cohAcc": (13, 2), "search.sq": (7, 4), "search.iirStep": (10, 4)},
        {"search.instEnergy": (10, 4), "search.iirDiff": (10, 4), "search.avgEnergy": (10, 4)},
        {"mf.product": (12, 9), "mf.acc": (12, 9)},
        {"rake.soft": (decoder_rail, soft_f), "mf.out": (7, 5)},
        {"rake.soft": (decoder_rail, soft_f), "search.cohAcc": (13, 2)},
        {"rake.weighted": (10, 11), "rake.mrc": (8, 11)},
        {"pilot.sym": (4, 3), "pilot.maAcc": (8, 3)},
    ]:
        edits = {node: wf for node, wf in group.items() if wf[0] < nodes[node][0]}
        if edits:
            yield edits


def tradeoffs(table):
    nodes = table["nodes"]
    vit = table["vit"]
    for depth in range(max(20, vit["depth"] - 6), vit["depth"] - 1):
        for node in ("pilot.hHat", "rake.weighted", "mf.coef", "adc.out", "mf.out",
                     "rake.sym", "rake.soft", "pilot.sym", "search.avgEnergy"):
            w, f = nodes[node]
            yield {"vit.depth": depth, node: (w + 1, f + 1)}
        for power in (.64, .8, .9, 1., 1.12, 1.25, 1.45):
            yield {"vit.depth": depth, "agc.targetPower": power}
    for node in ("pilot.sym", "rake.sym", "rake.soft", "mf.out", "search.cohAcc"):
        w, f = nodes[node]
        if w <= 2 or not f:
            continue
        for new_f in (f, f - 1):
            for boost in ("pilot.hHat", "rake.weighted", "mf.coef", "adc.out",
                          "pilot.maAcc", "rake.mrc"):
                other_w, other_f = nodes[boost]
                yield {node: (w - 1, new_f), boost: (other_w + 1, other_f + 1)}
    for scale in ("pilot.scaleCoef", "rake.scaleCoef"):
        w, f = nodes[scale]
        for fractional in (2, 3, 4):
            for shift in range(7, 11):
                yield {scale: (max(2, w - f + fractional), fractional), "vit.shift": shift}
    for shift in (8, 9, 10):
        for power in (.75, .84, .92, 1.0, 1.08, 1.17, 1.27):
            yield {"vit.shift": shift, "agc.targetPower": power}
    for rate_facing in ("pilot.sym", "rake.sym", "rake.soft", "mf.out"):
        w, f = nodes[rate_facing]
        if w <= 2:
            continue
        for power in (.76, .86, .95, 1.06, 1.17, 1.28):
            for new_f in range(max(0, f - 1), f + 1):
                yield {rate_facing: (w - 1, new_f), "agc.targetPower": power}
    if vit["q"] > 4:
        for shift, metric in ((8, 6), (9, 7)):
            changes = {"vit.q": 4, "vit.branchWidth": 5,
                       "vit.shift": shift, "vit.metricWidth": metric}
            w, f = nodes["rake.soft"]
            rail = max(2, f + 4 - shift)
            if rail < w:
                changes["rake.soft"] = (rail, f)
            for depth in range(vit["depth"], min(192, vit["depth"] + 3) + 1):
                yield {**changes, "vit.depth": depth}
                for boost in ("adc.out", "mf.coef", "pilot.hHat", "rake.weighted"):
                    w_boost, f_boost = nodes[boost]
                    yield {**changes, "vit.depth": depth, boost: (w_boost + 1, f_boost + 1)}
                for power in (.9, .95, 1.06, 1.12):
                    yield {**changes, "vit.depth": depth, "agc.targetPower": power}
            for narrow in ("rake.soft", "pilot.sym", "mf.out"):
                w, f = nodes[narrow]
                if w > 2 and f:
                    yield {**changes,
                           "vit.depth": vit["depth"] + 1, narrow: (w - 1, f - 1)}


def first_candidates(table):
    nodes = table["nodes"]
    ordered = [
        {"vit.depth": 37}, {"vit.metricWidth": 6},
        {"vit.depth": 37, "vit.metricWidth": 6}, {"vit.depth": 35}, {"vit.depth": 38},
        {"vit.q": 4, "vit.shift": 8, "vit.branchWidth": 5, "vit.metricWidth": 6},
        {"vit.q": 4, "vit.shift": 9, "vit.branchWidth": 5, "vit.metricWidth": 7},
        {"vit.q": 4, "vit.shift": 8, "vit.branchWidth": 5, "vit.metricWidth": 6, "vit.depth": 37},
        {"pilot.sym": (4, 3), "pilot.maAcc": (8, 3)}, {"rake.sym": (6, 6)},
        {"rake.soft": (7, 10)}, {"mf.out": (7, 5)}, {"pilot.sym": (4, 4)},
    ]
    for node in ("search.cohAcc", "search.avgEnergy", "mf.input", "mf.coef", "adc.out"):
        w, f = nodes[node]
        ordered.extend([{node: (w - 1, f)}, {node: (w - 1, f - 1)}])
    ordered.extend([
        {"vit.depth": 36, "adc.out": (8, 6)}, {"vit.depth": 36, "mf.coef": (8, 7)},
        {"vit.depth": 36, "pilot.hHat": (10, 11)},
        {"vit.depth": 36, "agc.targetPower": 1.12},
        {"vit.depth": 36, "agc.targetPower": .84},
        {"pilot.scaleCoef": (8, 6), "rake.scaleCoef": (8, 6)},
    ])
    return ordered


def best_structural(table, edits, seen, allow_equal=False):
    baseline = cost(table)
    baseline_noise = evaluate_noise_model(table).get("max_loss_db") or 0.
    parent_key = table_key(table)
    candidates = {}
    for priority, move in enumerate(edits):
        cfg = change(table, move)
        if not valid_width_table(cfg):
            continue
        key = table_key(cfg)
        if key in candidates or key in seen or key == parent_key:
            continue
        try:
            generate_svh(cfg)
            area = cost(cfg)
        except (AssertionError, ValueError, OverflowError):
            continue
        if area > baseline + EPSILON or (not allow_equal and area >= baseline - EPSILON):
            continue
        noise = evaluate_noise_model(cfg)
        hint = noise.get("max_loss_db")
        if not isinstance(hint, (int, float)) or not math.isfinite(hint):
            hint = None
        penalty = .08 if hint is None else max(0., min(.25, hint - baseline_noise))
        score = (baseline - area) / (1 + 10 * penalty)
        candidates[key] = (cfg, move, area, score, priority, hint)
    return list(candidates.values())


def candidate_path(cfg):
    key = table_key(cfg)
    path = OUT / "candidates" / f"{key}.json"
    if not path.exists():
        write_json(path, cfg)
    return path


def log_event(event, **fields):
    OUT.mkdir(parents=True, exist_ok=True)
    with LOG.open("a") as stream:
        fcntl.flock(stream, fcntl.LOCK_EX)
        stream.write(json.dumps(dict(event=event, epoch=time.time(), **fields),
                                allow_nan=False) + "\n")


def logged_events():
    if not LOG.exists():
        return []
    with LOG.open() as stream:
        fcntl.flock(stream, fcntl.LOCK_SH)
        return [json.loads(line) for line in stream]


def run_jobs(tables, count, jobs, bank, until, screen=False):
    queue = []
    for table in tables:
        for scenario in SCENARIOS:
            offset = 0. if table == WIDE else SEARCH_OFFSET
            queue.extend(items(table, scenario, offset, bank, 0, count))
    random.Random(257).shuffle(queue)
    if time.time() < until:
        evaluate(queue, jobs, 1 if screen else 3, deadline=until)


def readings(table, count, parent, bank):
    return {scenario: stats(table, scenario, SEARCH_OFFSET, bank, count, parent=parent)
            for scenario in SCENARIOS}


def ci_upper(summary):
    if not all(reading and reading["ci"] for reading in summary.values()):
        return math.inf
    return max(reading["ci"][1] for reading in summary.values())


def max_loss(summary):
    if not all(reading and reading["loss"] is not None for reading in summary.values()):
        return math.inf
    return max(reading["loss"] for reading in summary.values())


def viable_screen(summary):
    if any(data and data["loss"] is not None and data["ci"] and data["ci"][0] >= LIMIT
           for data in summary.values()):
        return False
    return max_loss(summary) < .55


def confirmation_priority(parent_summary, candidate_summary, saving):
    probability = 1.
    for scenario, candidate in candidate_summary.items():
        parent = parent_summary[scenario]
        if not (candidate and parent and parent["loss"] is not None):
            continue
        if "delta" in candidate:
            projected = parent["loss"] + candidate["delta"]
            interval = candidate["delta_ci"]
        else:
            projected = candidate["loss"]
            interval = candidate["ci"]
        scale = .035 if interval is None else max(.035, (interval[1]-interval[0]) / 3.92)
        z = (LIMIT - .022 - projected) / scale
        probability *= (.5 + .5 * math.erf(z / math.sqrt(2.)))
    return saving * max(.05, probability)


def choose_batch(catalog, batch_size, round_n, solo_cutoff, observations):
    # Alternate scarce simulator time among bit coordinates, coupled changes,
    # and a couple of aggressive options worth exploring despite model loss.
    ranked = sorted(catalog, key=lambda row: (-row[3], row[4]))
    singles = [row for row in ranked if len(row[1]) == 1]
    coupled = [row for row in ranked if len(row[1]) > 1 and row[4] < solo_cutoff]
    exchanges = [row for row in ranked if row[4] >= solo_cutoff]
    rotations = [singles, coupled, exchanges]
    offset = round_n % len(rotations)
    rotations = rotations[offset:] + rotations[:offset]
    selected = []
    for index in range(batch_size):
        queue = rotations[index % len(rotations)]
        if queue:
            selected.append(queue.pop(0))
    keys = {table_key(row[0]) for row in selected}
    selected.extend(row for row in ranked if table_key(row[0]) not in keys)
    chosen = selected[:max(1, batch_size - 1)]
    chosen_keys = {table_key(row[0]) for row in chosen}
    remaining = [row for row in ranked if table_key(row[0]) not in chosen_keys]
    if batch_size > 1 and remaining:
        # Keep sampling the low-area-sensitivity coordinates as well as RAM.
        fresh_axis = min(remaining, key=lambda row: (
            len(row[1]) > 1, min(observations[key] for key in row[1]), -row[3]))
        chosen.append(fresh_axis)
    return chosen


def checkpoint(cfg, area, move, summary, parent, bank):
    cfg = {**cfg, "name": "bisect_extreme",
           "description": "Area-optimized CDMA receiver from paired MATLAB BER search"}
    parent_key = table_key(parent)
    with (OUT / "checkpoint.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        if FINAL.exists() and cost(FINAL) <= area + EPSILON:
            return False
        write_json(FINAL, cfg)
        log_event("accepted", key=table_key(cfg), area=area, move=move,
                  summary=summary, parent=parent_key, bank=bank)
    print(f"Accepted {table_key(cfg)} {area:,.2f} um² {move} — "
          f"{max_loss(summary):.4f} dB worst, upper {ci_upper(summary):.4f} dB", flush=True)
    return True


def search(args):
    until = args.until or time.time() + 3000
    baseline = json.loads(BASE.read_text())
    initial = not FINAL.exists()
    best = json.loads(FINAL.read_text()) if not initial else baseline
    bank = args.bank
    run_jobs([WIDE, candidate_path(best)], args.medium, args.jobs, bank, until)
    round_n = 0
    while time.time() < until:
        round_n += 1
        if FINAL.exists():
            best = json.loads(FINAL.read_text())
        parent = candidate_path(best)
        parent_key = table_key(parent)
        history = logged_events()
        known = {entry["key"] for entry in history if entry["event"] == "confirm"
                 and entry["bank"] == bank and entry["parent"] == parent_key}
        observations = Counter(axis for entry in history if entry["event"] == "screen"
                               and entry["bank"] == bank for axis in entry["move"])
        if initial:
            first = first_candidates(best)
            catalog = best_structural(best, first, known)
            current = sorted(catalog, key=lambda row: row[4])[:args.batch]
        else:
            current = []
        if not current:
            initial = False
            direct = list(proposals(best))
            catalog = best_structural(best, [*direct, *tradeoffs(best)], known)
            current = choose_batch(catalog, args.batch, round_n, len(direct), observations)
        if not current:
            log_event("catalog_exhausted", parent=parent_key, bank=bank, evaluated=len(known))
            break
        paths = [candidate_path(row[0]) for row in current]
        parent_summary = readings(parent, args.medium, None, bank)
        parent_area = cost(best)
        print(f"Round {round_n}, {len(current)} candidates from {parent_key}", flush=True)
        run_jobs(paths, args.screen, args.jobs, bank, until, screen=True)
        if time.time() >= until:
            return
        finalists = []
        for (cfg, edit, area, score, _, hint), path in zip(current, paths, strict=True):
            summary = readings(path, args.screen, parent, bank)
            key = table_key(cfg)
            log_event("screen", key=key, parent=parent_key, move=edit, area=area,
                      model_hint=hint, summary=summary, bank=bank)
            if viable_screen(summary):
                finalists.append((area, cfg, edit, path, summary))
            else:
                log_event("confirm", key=key, parent=parent_key, area=area, move=edit,
                          summary=summary, bank=bank, status="screen_reject")
        finalists.sort(key=lambda row: (-confirmation_priority(parent_summary, row[-1],
                                                                parent_area - row[0]), row[0]))
        promoted = False
        for area, cfg, edit, path, _ in finalists:
            if time.time() >= until:
                return
            if FINAL.exists() and table_key(FINAL) != parent_key:
                break
            for count in (args.medium, args.confirm):
                run_jobs([WIDE, parent, path], count, args.jobs, bank, until)
                summary = readings(path, count, parent, bank)
                if time.time() >= until:
                    return
                if ci_upper(summary) < LIMIT or any(
                    data and data["ci"] and data["ci"][0] >= LIMIT for data in summary.values()
                ):
                    break
            key = table_key(cfg)
            accepted = ci_upper(summary) < LIMIT
            log_event("confirm", key=key, parent=parent_key, move=edit, area=area,
                      summary=summary, bank=bank, status="pass" if accepted else "reject")
            if accepted and checkpoint(cfg, area, edit, summary, parent, bank):
                best = cfg
                initial = False
                promoted = True
                break
        if not promoted:
            print(f"Round {round_n} closed with the same incumbent", flush=True)


def probe_moves(args):
    base_path = args.parent or (FINAL if FINAL.exists() else BASE)
    base = json.loads(base_path.read_text())
    parent = candidate_path(base)
    moves = json.loads(args.moves.read_text())
    catalog = best_structural(base, moves, set(), allow_equal=args.allow_equal_area)
    until = args.until or time.time() + 3600
    run_jobs([WIDE, parent], args.medium, args.jobs, args.bank, until)
    parent_summary = readings(parent, args.medium, None, args.bank)
    paths = [candidate_path(row[0]) for row in catalog]
    run_jobs(paths, args.screen, args.jobs, args.bank, until, screen=True)
    finalist = []
    parent_area = cost(base)
    parent_key = table_key(parent)
    for (cfg, move, area, _, _, hint), path in zip(catalog, paths, strict=True):
        screen = readings(path, args.screen, parent, args.bank)
        fields = dict(key=table_key(cfg), parent=parent_key, move=move,
                      area=area, model_hint=hint, summary=screen, bank=args.bank)
        log_event("screen", **fields)
        if viable_screen(screen):
            rank = confirmation_priority(parent_summary, screen, parent_area - area)
            finalist.append((rank, cfg, path, fields))
        else:
            log_event("confirm", **fields, status="screen_reject")
    ranked = sorted(finalist, key=lambda row: -row[0])
    for _, cfg, path, fields in ranked[:args.confirm_top]:
        if time.time() >= until:
            break
        run_jobs([path, WIDE, parent], args.medium, args.jobs, args.bank, until)
        if time.time() >= until:
            break
        result = readings(path, args.medium, parent, args.bank)
        accepted = ci_upper(result) < LIMIT
        record = {**fields, "summary": result, "status": "pass" if accepted else "reject"}
        log_event("confirm", **record)
        print(json.dumps(record), flush=True)
        if accepted:
            checkpoint(cfg, fields["area"], fields["move"], result, parent, args.bank)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--jobs", type=int, choices=range(1, 8), default=7)
    parser.add_argument("--bank", type=int, default=0)
    parser.add_argument("--until", type=float)
    parser.add_argument("--screen", type=int, default=3)
    parser.add_argument("--medium", type=int, default=12)
    parser.add_argument("--confirm", type=int, default=25)
    parser.add_argument("--batch", type=int, default=8)
    parser.add_argument("--moves", type=Path, help="Try a JSON list of coupled moves")
    parser.add_argument("--parent", type=Path, help="Fix the parent for an explicit list of moves")
    parser.add_argument("--confirm-top", type=int, help="Limit confirmations after screening explicit moves")
    parser.add_argument("--allow-equal-area", action="store_true",
                        help="Screen area-neutral calibration moves without promoting them")
    args = parser.parse_args()
    if args.confirm_top is not None and args.confirm_top < 0:
        parser.error("--confirm-top must be nonnegative")
    if args.moves:
        probe_moves(args)
    else:
        search(args)


if __name__ == "__main__":
    main()
