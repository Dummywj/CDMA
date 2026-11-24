#!/usr/bin/env python3
"""Search the Round 2 table by single-bit, coupled, and bounded multibit moves."""
import argparse
from collections import Counter
from copy import deepcopy
import fcntl
import itertools
import json
import math
from pathlib import Path
import time

from extreme_eval import (BEST, OUT, RACE, SLOTS, START, atomic_json, evaluate,
                          profile_id)

LIMIT = 0.40
LOG = OUT / "extreme_log.jsonl"
STATE = RACE / "search_state.json"
THRESHOLDS = ("agc.acc", "agc.threshLo", "agc.threshHi")
NODE_PRIORITY = (
    "pilot.sym", "rake.soft", "rake.sym", "mf.out", "search.cohAcc",
    "mf.input", "search.instEnergy", "search.avgEnergy", "adc.out", "mf.coef",
    "mf.product", "mf.acc", "pilot.hHat", "rake.weighted", "rake.mrc",
    "search.cohScaled", "search.sq",
)
BLOCKS = (
    ("adc.out", "mf.input"), ("mf.out", "finger.input"),
    ("finger.input", "finger.despread", "pilot.acc", "rake.acc"),
    ("mf.input", "mf.product", "mf.acc"), ("mf.coef", "mf.product", "mf.acc"),
    ("search.input", "search.despread", "search.cohAcc"),
    ("search.cohScaled", "search.sq", "search.instEnergy", "search.avgEnergy",
     "search.iirDiff", "search.iirStep", "search.floorSum"),
    ("search.instEnergy", "search.avgEnergy", "search.iirDiff", "search.iirStep"),
    ("search.instEnergy", "search.avgEnergy"), ("pilot.sym", "pilot.maAcc"),
    ("pilot.sym", "pilot.maAcc", "pilot.hHat"), ("pilot.acc", "pilot.shift", "pilot.sym"),
    ("rake.acc", "rake.shift", "rake.sym"), ("rake.weighted", "rake.mrc"),
    ("rake.soft", "rake.repAcc"), ("rake.weighted", "rake.mrc", "rake.soft"),
    ("agc.sq", *THRESHOLDS), ("agc.detector", "agc.sq"),
    ("adc.out", "agc.detector", "mf.input"),
)


def storage(p):
    w = {name: value[0] for name, value in p["nodes"].items()}
    vit = p["vit"]
    return {
        "mf_history": 94 * w["mf.input"],
        "delay_buf": 192 * w["mf.out"],
        "searcher": 64 * (2 * w["search.cohAcc"] + w["search.instEnergy"] + w["search.avgEnergy"]),
        "pilot_history": 254 * (2 * w["pilot.sym"] + 17),
        "traffic_history": 126 * (2 * w["rake.sym"] + 1),
        "deinterleaver": 384 * w["rake.soft"],
        "survivors": 256 * vit["depth"],
        "viterbi_work": 384 * vit["q"] + 512 * (vit["metricWidth"] + 1) + 192,
    }


def cost(p):
    w = {name: value[0] for name, value in p["nodes"].items()}
    vit = p["vit"]
    arithmetic = (4 * w["mf.input"] * w["mf.coef"]
                  + 3 * w["pilot.hHat"] * w["rake.sym"]
                  + 2 * w["search.cohScaled"] ** 2 + 2 * w["agc.detector"] ** 2)
    # Credit the transition that moves both Viterbi metric banks into SRAM22.
    work_dff_penalty = 1500 * (vit["metricWidth"] > 7 or vit["q"] > 8)
    return sum(storage(p).values()) + 5 * sum(w.values()) + arithmetic + work_dff_penalty


def valid(profile):
    nodes = profile["nodes"]
    vit = profile["vit"]
    thresholds = [nodes[key][1] for key in THRESHOLDS]
    return (all(w >= 2 and 0 <= f <= 52 for w, f in nodes.values())
            and len(set(thresholds)) == 1 and 2 <= vit["q"] <= 13
            and vit["branchWidth"] >= vit["q"] + 1 and 2 <= vit["metricWidth"] <= 40
            and 1 <= vit["depth"] <= 192 and -52 <= vit["shift"] <= 52
            and 0.5 <= profile["agc"]["targetPower"] <= 2.0)


def differences(parent, candidate):
    return {f"{group}.{key}": [before, candidate[group][key]]
            for group in ("nodes", "vit", "agc") for key, before in parent[group].items()
            if before != candidate[group][key]}


def single_node_move(changes):
    if len(changes) != 1:
        return None
    key, (before, after) = next(iter(changes.items()))
    if key.startswith("nodes.") and before[0] == after[0] + 1:
        return key, after[1] - before[1]
    return None


def combine_single_moves(parent, candidates):
    """Try together up to three independent cuts with small measured deltas."""
    combined = deepcopy(parent)
    nodes = set()
    for candidate in candidates:
        changes = differences(parent, candidate)
        if not single_node_move(changes):
            continue
        key, (_, fmt) = next(iter(changes.items()))
        node = key.removeprefix("nodes.")
        if node in nodes:
            continue
        combined["nodes"][node] = fmt
        nodes.add(node)
        if len(nodes) == 3:
            break
    if len(nodes) >= 2 and valid(combined) and cost(combined) < cost(parent):
        return combined
    return None


def change(parent, *, node_steps=(), vit=None, target=None):
    candidate = deepcopy(parent)
    for node, w_step, f_step in node_steps:
        w, f = candidate["nodes"][node]
        candidate["nodes"][node] = [w + w_step, f + f_step]
    if vit:
        candidate["vit"].update(vit)
    if target is not None:
        candidate["agc"]["targetPower"] = target
    return candidate


def probes(parent, round_no):
    vit = parent["vit"]
    depth, metric, q, shift = (vit[k] for k in ("depth", "metricWidth", "q", "shift"))
    # Seed the high-leverage survivor and path-metric search with coarse steps.
    for amount in (1, 4, 8, 12, 16, 24) if round_no == 1 else (1, 3, 6):
        yield change(parent, vit={"depth": depth - amount})
    for amount in (1, 2, 3):
        yield change(parent, vit={"metricWidth": metric - amount})
    if vit["branchWidth"] > q + 1:
        yield change(parent, vit={"branchWidth": vit["branchWidth"] - 1})
    for shift_step, metric_step in itertools.product((0, -1, 1, -2), (0, -1, -2)):
        yield change(parent, vit={"q": q - 1, "branchWidth": q,
                                  "shift": shift + shift_step, "metricWidth": metric + metric_step})

    keys = list(dict.fromkeys([*NODE_PRIORITY, *parent["nodes"]]))
    for node in keys:
        for drop_f in (0, -1):
            if drop_f and node in THRESHOLDS:
                steps = [(key, -1, -1) for key in THRESHOLDS]
                yield change(parent, node_steps=[(key, -int(key == node), -1) for key in THRESHOLDS])
            else:
                steps = [(node, -1, drop_f)]
            yield change(parent, node_steps=steps)

    for group in BLOCKS:
        for f_steps in ((0,) * len(group), (-1,) * len(group)):
            yield change(parent, node_steps=[(key, -1, f) for key, f in zip(group, f_steps)])
    for w_step, f_step, shift_step in itertools.product((-1, -2), (0, -1), (0, 1, -1)):
        yield change(parent, node_steps=[("rake.soft", w_step, f_step)],
                     vit={"shift": shift + shift_step})
    for f_delta in (1, -1):
        for node in ("pilot.sym", "rake.sym", "rake.weighted", "rake.soft", "mf.out",
                     "pilot.hHat", "search.avgEnergy"):
            yield change(parent, node_steps=[(node, -1, f_delta)])
    for target in (0.55, 0.65, 0.75, 0.85, 0.95, 1.05, 1.15, 1.3, 1.5, 1.75, 2.0):
        for f_delta in (0, -1):
            yield change(parent, node_steps=[("adc.out", -1, f_delta), ("mf.input", -1, f_delta)],
                         target=target)
        yield change(parent, node_steps=[(key, -1, 0) for key in THRESHOLDS], target=target)
    # Width redistribution can buy back errors at a relatively cheap node.
    for regain, reduce in (
        ("rake.weighted", "rake.soft"), ("rake.mrc", "rake.soft"),
        ("rake.scaleCoef", "rake.sym"), ("pilot.hHat", "pilot.sym"),
        ("pilot.shift", "pilot.sym"), ("mf.acc", "mf.out"),
        ("search.despread", "search.cohAcc"), ("mf.coef", "mf.input"),
    ):
        for regain_f, reduce_f in itertools.product((0, 1), (0, -1)):
            yield change(parent, node_steps=[(regain, 1, regain_f), (reduce, -1, reduce_f)])
    # Couple shift-only retuning to storage cuts, for cases where the default
    # soft quantizer leaves too little headroom for the greedy single move.
    for shift_step, metric_step, depth_step in itertools.product((-1, 1, 2), (0, -1, -2), (0, -2)):
        yield change(parent, vit={"shift": shift + shift_step,
                                  "metricWidth": metric + metric_step,
                                  "depth": depth + depth_step})


def paired_node_probes(parent):
    """Continue with both independent one-bit directions after the targeted sweep."""
    keys = list(dict.fromkeys([*NODE_PRIORITY, *parent["nodes"]]))
    for first, second in itertools.combinations(keys, 2):
        for first_frac, second_frac in itertools.product((0, -1), repeat=2):
            if (first in THRESHOLDS and first_frac) or (second in THRESHOLDS and second_frac):
                continue
            yield change(parent, node_steps=[(first, -1, first_frac), (second, -1, second_frac)])


def write_log(event, **fields):
    record = dict(event=event, timestamp=int(time.time()), **fields)
    with LOG.open("a") as stream:
        stream.write(json.dumps(record, allow_nan=False, separators=(",", ":")) + "\n")
        stream.flush()
    short = {k: v for k, v in record.items() if k not in ("results", "timestamp")}
    if "results" in record:
        short["losses"] = [v.get("loss") for v in record["results"].values()]
    print(json.dumps(short, allow_nan=False), flush=True)


def checkpoint(profile, state):
    candidate = deepcopy(profile)
    candidate["name"] = "heuristic_extreme"
    candidate["description"] = "Round 3 paired-BER search derived from heuristic_aggressive"
    key = profile_id(candidate)
    atomic_json(RACE / "profiles" / f"{key}.json", candidate)
    # Persist state first. Restart always reconciles BEST with the state file.
    state["incumbent"] = key
    atomic_json(STATE, state)
    atomic_json(BEST, candidate)


def from_checkpoint(key):
    return json.loads((RACE / "profiles" / f"{key}.json").read_text())


def passed(result, loss_limit, *, require_ci=False):
    return all(row["loss"] is not None and row["loss"] < loss_limit
               and row["mean_lock"] >= row["wide_mean_lock"] - 0.02
               and (not require_ci or (row["bracketed"] and row.get("high", math.inf) < LIMIT))
               for row in result.values())


def record_screen(parent, candidate, result, parent_screen, parent_loss):
    adjusted = {s: row["loss"] - parent_screen[s]["loss"] + parent_loss[s]
                for s, row in result.items()}
    ok = (max(adjusted.values()) < 0.56
          and all(row["mean_lock"] >= row["wide_mean_lock"] - 0.02
                  for row in result.values()))
    write_log("screen" if ok else "reject_screen", parent=profile_id(parent),
              candidate=profile_id(candidate), changes=differences(parent, candidate),
              results=result, adjusted=adjusted, storage=sum(storage(candidate).values()))
    return ok, adjusted


def audited(profile, state, jobs, prior_loss):
    name = profile_id(profile)
    profiles = [profile]
    previous = state.get("previous")
    if previous and previous != state["audited"]:
        other = from_checkpoint(previous)
        if profile["nodes"] == other["nodes"] and profile["agc"] == other["agc"]:
            profiles.append(other)
    write_log("audit_start", candidates=[profile_id(p) for p in profiles])
    measurements = evaluate(profiles, "audit", jobs)
    state["since_audit"] = 0
    survivors = []
    for candidate in profiles:
        key = profile_id(candidate)
        result = measurements[key]
        ok = passed(result, LIMIT, require_ci=True)
        write_log("audit", candidate=key, passed=ok, results=result, storage=sum(storage(candidate).values()))
        if ok:
            survivors.append(candidate)
            prior_loss[key] = {s: row["loss"] for s, row in result.items()}
        else:
            state["failed_audits"].append(key)
    if survivors:
        incumbent = min(survivors, key=cost)
        key = profile_id(incumbent)
        state["audited"] = key
        for candidate in sorted(survivors, key=cost, reverse=True):
            candidate_key = profile_id(candidate)
            if candidate_key not in state["audited_history"]:
                state["audited_history"].append(candidate_key)
        checkpoint(incumbent, state)
        if key != name:
            write_log("rollback", candidate=name, restored=key)
        return incumbent
    incumbent = from_checkpoint(state["audited"])
    checkpoint(incumbent, state)
    write_log("rollback", candidate=name, restored=state["audited"])
    return incumbent


def search(args):
    start_profile = json.loads(START.read_text())
    start_key = profile_id(start_profile)
    if STATE.exists():
        state = json.loads(STATE.read_text())
        parent = from_checkpoint(state["incumbent"])
    else:
        parent = start_profile
        state = dict(start=args.start, incumbent=start_key, audited=start_key, audited_history=[start_key],
                     failed_audits=[], accepted=0, since_audit=0, rounds=0, stalled=0)
    checkpoint(parent, state)
    measured = set()
    coverage = Counter()
    prior_loss = {start_key: dict(zip(("awgn", "qs_integer", "qs_half"), (0.169, 0.199, 0.210)))}
    if LOG.exists():
        for line in LOG.read_text().splitlines():
            row = json.loads(line)
            if (row["event"] == "confirm" and
                    (row["passed"] or "adjusted" in row or not passed(row["results"], 0.445))):
                measured.add((row["parent"], row["candidate"]))
            if row["event"] == "reject_screen" and "adjusted" in row:
                measured.add((row["parent"], row["candidate"]))
            if row["event"] in ("screen", "reject_screen") and "adjusted" in row:
                coverage[single_node_move(row["changes"])] += 1
            if row["event"] == "checkpoint" or (
                    row["event"] in ("confirm", "audit") and row["passed"]):
                prior_loss[row["candidate"]] = row.get("adjusted") or {
                    s: result["loss"] for s, result in row["results"].items()}
            if row["event"] == "checkpoint" and row["candidate"] == state["incumbent"]:
                state.setdefault("previous", row["parent"])
    if not LOG.exists():
        write_log("start", candidate=profile_id(parent), storage=sum(storage(parent).values()))

    cutoff = args.until
    if state["since_audit"] >= args.audit_every and time.time() + 2400 < cutoff:
        parent = audited(parent, state, args.jobs, prior_loss)
    while time.time() < cutoff:
        state["rounds"] += 1
        parent_key = profile_id(parent)
        options = {}
        candidates = itertools.chain(probes(parent, state["rounds"]), paired_node_probes(parent))
        for candidate in candidates:
            key = profile_id(candidate)
            if (key not in state["failed_audits"] and (parent_key, key) not in measured
                    and valid(candidate) and cost(candidate) < cost(parent)):
                options.setdefault(key, candidate)
        if not options:
            if state["since_audit"]:
                previous = profile_id(parent)
                parent = audited(parent, state, args.jobs, prior_loss)
                if previous != profile_id(parent):
                    continue
            write_log("neighborhood_finished", candidate=profile_id(parent))
            break

        moved = False
        candidates = list(options.values())
        if state["accepted"] >= 4 and state["rounds"] % 3 != 0:
            # Make progress on unmeasured node directions even when storage-heavy
            # knobs keep producing acceptable neighbors on successive rounds.
            def order(candidate):
                move = single_node_move(differences(parent, candidate))
                return 0 if move and coverage[move] == 0 else 1
            candidates.sort(key=order)
        for offset in range(0, len(candidates), args.batch):
            if time.time() + 120 >= cutoff:
                break
            batch = candidates[offset:offset + args.batch]
            screened = evaluate([parent, *batch], "screen", args.jobs)
            promote = []
            small_delta = []
            for candidate in batch:
                key = profile_id(candidate)
                result = screened[key]
                changes = differences(parent, candidate)
                coverage[single_node_move(changes)] += 1
                # Remove the incumbent's screening-seed offset before filtering.
                ok, adjusted = record_screen(parent, candidate, result, screened[parent_key],
                                             prior_loss[parent_key])
                if ok:
                    promote.append(candidate)
                    if all(loss - prior_loss[parent_key][s] <= 0.015
                           for s, loss in adjusted.items()):
                        small_delta.append(candidate)
                else:
                    measured.add((parent_key, key))
            combined = combine_single_moves(parent, sorted(small_delta, key=cost))
            if combined is not None and time.time() + 300 < cutoff:
                key = profile_id(combined)
                if (parent_key, key) not in measured and key not in state["failed_audits"]:
                    result = evaluate([combined], "screen", args.jobs)[key]
                    ok, _ = record_screen(parent, combined, result, screened[parent_key],
                                          prior_loss[parent_key])
                    if ok:
                        promote.append(combined)
                    else:
                        measured.add((parent_key, key))
            for candidate in sorted(promote, key=cost):
                if time.time() + 90 >= cutoff:
                    break
                key = profile_id(candidate)
                confirmed = evaluate([parent, candidate], "confirm", args.jobs)
                result = confirmed[key]
                adjusted = {
                    s: row["loss"] - confirmed[parent_key][s]["loss"] + prior_loss[parent_key][s]
                    for s, row in result.items()
                    if row["loss"] is not None and confirmed[parent_key][s]["loss"] is not None
                }
                # The incumbent's larger audit corrects the shared small-sample bias.
                # Reject a large absolute loss even if the differential looks favorable.
                ok = (passed(result, 0.445) and len(adjusted) == len(result)
                      and max(adjusted.values()) < args.confirm_loss)
                write_log("confirm", parent=parent_key, candidate=key, passed=ok, results=result,
                          adjusted=adjusted, changes=differences(parent, candidate),
                          storage=sum(storage(candidate).values()))
                measured.add((parent_key, key))
                if not ok:
                    continue
                state["accepted"] += 1
                state["since_audit"] += 1
                state["previous"] = parent_key
                prior_loss[key] = adjusted
                checkpoint(candidate, state)
                write_log("checkpoint", parent=parent_key, candidate=key,
                          changes=differences(parent, candidate), storage=sum(storage(candidate).values()),
                          cost=cost(candidate), results=result, adjusted=adjusted)
                parent = candidate
                moved = True
                if time.time() + 2400 < cutoff and state["since_audit"] >= args.audit_every:
                    parent = audited(parent, state, args.jobs, prior_loss)
                break
            if moved:
                break
        if not moved:
            if time.time() + 120 >= cutoff:
                break
            state["stalled"] += 1
            if state["since_audit"]:
                parent = audited(parent, state, args.jobs, prior_loss)
            checkpoint(parent, state)
    write_log("search_end", incumbent=profile_id(parent), audited=state["audited"],
              accepted=state["accepted"], rounds=state["rounds"], storage=sum(storage(parent).values()))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--start", type=int, required=True, help="Race start as Unix seconds")
    parser.add_argument("--until", type=int, help="Stop scheduling search work by this Unix time")
    parser.add_argument("--jobs", type=int, choices=range(1, SLOTS + 1), default=SLOTS)
    parser.add_argument("--batch", type=int, default=5)
    parser.add_argument("--confirm-loss", type=float, default=0.355)
    parser.add_argument("--audit-every", type=int, default=4)
    args = parser.parse_args()
    if args.until is None:
        args.until = args.start + 26280
    RACE.mkdir(parents=True, exist_ok=True)
    with (RACE / "search.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        search(args)


if __name__ == "__main__":
    main()
