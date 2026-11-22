#!/usr/bin/env python3
"""Run and analyze N3-style paired BER verification of searched width tables."""

import argparse
from concurrent.futures import ThreadPoolExecutor
import csv
import json
import math
from pathlib import Path
import shlex
from statistics import mean
import subprocess
import sys
from tempfile import TemporaryDirectory
import time

ROOT = Path(__file__).resolve().parents[3]
LINK = ROOT / "hardware/link"
OUT = ROOT / "results/link-verify"
sys.path.insert(0, str(LINK / "noise"))
from gen_n3_jobs import N3, SCENARIOS
from link_noise_model import _load_params, evaluate_noise_model
from n3_pair_stats import samples
from summarize_n3 import awgn_curve_influences, paired_loss, read_shards, with_n3_awgn_curve

TABLES = ("enum_best", "greedy_best", "bisect_best", "enum_probe_int")
WIDE = "wide_f1"
FLOAT = "float"
REMOTE = "cherry@192.168.0.100"
REMOTE_ROOT = "cdma-verify"
OP_POINTS = {9600: (2.512, 15.167, 15.184), 4800: (2.50, 15.0, 15.0),
             2400: (2.85, 14.7, 14.7)}
DELAYS = (0, 7, 7.5)
CAL_OFFSETS = ((-0.40, 0.40), (-0.75, 0.75))
Z95 = 1.95996398454


def table_path(table):
    return LINK / "widths/search" / f"{table}.json"


def job_id(table, rate, scenario, offset=0):
    suffix = f"_{offset:+.3f}" if offset else ""
    return f"{table}_{rate}_{scenario}{suffix}"


def load_shards(identifier):
    return {int(path.stem): json.loads(path.read_text())
            for path in sorted((OUT / "shards" / identifier).glob("*.json"))}


def reused_wide(scenario):
    return read_shards(f"n3_ref_{scenario}") | {
        int(path.stem): json.loads(path.read_text())
        for path in (N3.with_name("n5") / "shards" / f"n5_ref_{scenario}").glob("*.json")
    }


def run(command, **kwargs):
    subprocess.run(command, check=True, cwd=ROOT, **kwargs)


def sync_results():
    run(["rsync", "-a", "--include=*/", "--include=*.json", "--exclude=*",
         f"{REMOTE}:{REMOTE_ROOT}/results/link-verify/shards/", str(OUT / "shards")])


def schedule(args):
    if not (0 <= args.local <= 14 and 0 <= args.cherry <= 18 and args.local + args.cherry > 0):
        raise ValueError("Use 0–14 local workers and 0–18 workers on cherry, at least one in total")
    out = OUT / "schedule"
    out.mkdir(parents=True, exist_ok=True)
    (OUT / "shards").mkdir(exist_ok=True)
    if args.cherry:
        run(["ssh", REMOTE, f"mkdir -p {REMOTE_ROOT}/results/link-verify/shards"])
        sync_results()

    pending = []
    for idx, (scenario, delay, ebno) in enumerate(zip(SCENARIOS, DELAYS, OP_POINTS[args.rate], strict=True)):
        tables = args.tables if args.skip_reference else args.tables + [WIDE, FLOAT]
        for table in tables:
            offsets = (0,)
            if args.rate != 9600 and table == WIDE:
                offsets += CAL_OFFSETS[bool(idx)]
            for offset in offsets:
                if offset:
                    count = args.calibration[bool(idx)]
                else:
                    count = args.shards[bool(idx)]
                identifier = job_id(table, args.rate, scenario, offset)
                done = set(load_shards(identifier))
                if args.rate == 9600 and table == WIDE:
                    done |= reused_wide(scenario).keys()
                job = dict(id=identifier, table=table, rate=args.rate, delay=delay, ebno=ebno + offset)
                for shard in sorted(set(range(1, count + 1)) - done):
                    cost = (90 if idx else 16) * (0.65 if table == FLOAT else 1)
                    pending.append((table not in (args.tables[0], WIDE, FLOAT), shard, cost, job))

    loads = [0.] * (args.local + args.cherry)
    schedules = [{} for _ in loads]
    for _, shard, cost, job in sorted(pending, key=lambda item: (item[0], item[1], -item[2])):
        slot = min(range(len(loads)), key=loads.__getitem__)
        batch = schedules[slot].setdefault(job["id"], job | {"shards": []})
        batch["shards"].append(shard)
        loads[slot] += cost
    label = f"{args.rate}_{int(time.time())}"
    workers = []
    logs = OUT / "logs"
    logs.mkdir(exist_ok=True)
    for slot, batch in enumerate(schedules):
        if not batch:
            continue
        cherry = slot >= args.local
        name = f'{label}_{"cherry" if cherry else "local"}_{slot:02}'
        path = out / f"{name}.json"
        # Keep the first pending shard of each job early in every schedule.
        ordered = sorted(batch.values(), key=lambda job: job["shards"][0])
        path.write_text(json.dumps(ordered) + "\n")
        workers.append((name, path, cherry))

    remote_workers = [(name, path) for name, path, cherry in workers if cherry]
    if remote_workers:
        run(["ssh", REMOTE, f"mkdir -p {REMOTE_ROOT}/results/link-verify/schedule"])
        run(["rsync", "-a", *(str(path) for _, path in remote_workers),
             f"{REMOTE}:{REMOTE_ROOT}/results/link-verify/schedule/"])

    def launch(worker, ssh_options):
        name, _, cherry = worker
        expression = f"addpath('matlab/link_verify'); verify_worker('{name}')"
        command = ["matlab", "-singleCompThread", "-batch", expression]
        if cherry:
            command = ["ssh", *ssh_options, REMOTE, f"cd {REMOTE_ROOT} && {shlex.join(command)}"]
        with (logs / f"{name}.log").open("w") as stream:
            return subprocess.run(command, cwd=ROOT, stdout=stream, stderr=subprocess.STDOUT).returncode

    print(f"{len(pending)} pending shards across {len(workers)} MATLAB processes", flush=True)
    if workers:
        with TemporaryDirectory(prefix="cdma-verify-") as control:
            sockets = [["-S", str(Path(control) / f"ssh{i}")] for i in range(2)]
            connections = {name: sockets[i // 9] for i, (name, _) in enumerate(remote_workers)}
            active = sockets[:math.ceil(len(remote_workers) / 9)]
            for options in active:
                run(["ssh", *options, "-fNM", REMOTE])
            try:
                with ThreadPoolExecutor(len(workers)) as pool:
                    statuses = list(pool.map(lambda worker: launch(worker, connections.get(worker[0], [])), workers))
            finally:
                for options in active:
                    run(["ssh", *options, "-O", "exit", REMOTE], stdout=subprocess.DEVNULL)
        if args.cherry:
            sync_results()
        if any(statuses):
            raise RuntimeError(f"MATLAB workers failed: {dict(zip((w[0] for w in workers), statuses))}")


def n3_curve(params):
    points, paired = [], {}
    manifest = json.loads((N3 / "manifest.json").read_text())
    for job in manifest["jobs"]:
        if job["group"] != "curve":
            continue
        shards = read_shards(job["id"])
        samples = {index: sum(row["errors"]) / sum(row["bits"]) for index, row in shards.items()}
        points.append(dict(ebno_db=job["ebno_db"], shards=len(samples),
                           ber=sum(samples.values()) / len(samples)))
        paired[job["ebno_db"]] = samples
    points.sort(key=lambda point: point["ebno_db"])
    return with_n3_awgn_curve(params, points), awgn_curve_influences(params, points, paired)


def low_awgn_curve(params, rate, wide, edges):
    at = OP_POINTS[rate][0]
    ber_samples = [{key: sum(row["errors"]) / sum(row["bits"]) for key, row in data.items()}
                   for data in (edges[0], wide, edges[1])]
    if any(len(data) < 2 for data in ber_samples):
        return None
    bers = [mean(data.values()) for data in ber_samples]
    if not bers[0] > bers[1] > bers[2] > 0:
        return None

    def calibrated(values):
        logs = [math.log(value) for value in values]
        points = [at + CAL_OFFSETS[0][0], at, at + CAL_OFFSETS[0][1]]
        high = (logs[-2] - logs[-1]) / (points[-1] - points[-2])
        low = (logs[0] - logs[1]) / (points[1] - points[0])
        # Match the endpoint segment if a realized candidate BER is outside it.
        curve = dict(ebno_db=[points[0] - 1, *points], hi_slope=high)
        return params | {"awgn_ber_curve": curve, "_log_ber": [logs[0] + low, *logs]}

    influences = []
    for j, data in enumerate(ber_samples):
        center = bers[j]
        step = center * 0.001
        lo, hi = bers.copy(), bers.copy()
        lo[j] -= step
        hi[j] += step
        denom = math.sqrt(len(data) * (len(data) - 1))
        scores = {key: (value - center) / denom for key, value in data.items()}
        influences.append((calibrated(lo), calibrated(hi), scores, step))
    return calibrated(bers), influences, bers


def qs_ber_scores(groups, weights, column):
    bers = [mean(row[column] for _, row in group) for group in groups]
    scores = {}
    for group, weight, ber in zip(groups, weights, bers, strict=True):
        factor = weight / math.sqrt(len(group) * (len(group) - 1))
        for key, row in group:
            scores[key] = factor * (row[column] - ber)
    return sum(weight * ber for weight, ber in zip(weights, bers, strict=True)), scores


def low_qs_curve(edges):
    if any(len(data) < 2 for data in edges):
        return None
    stats = [qs_ber_scores(*samples([data], awgn=False)[1:], 0) for data in edges]
    (low, low_scores), (high, high_scores) = stats
    if not low > high > 0:
        return None
    span = CAL_OFFSETS[1][1] - CAL_OFFSETS[1][0]
    slope = math.log(low / high) / span
    derivatives = {key: (low_scores.get(key, 0) / low - high_scores.get(key, 0) / high) / span
                   for key in low_scores.keys() | high_scores.keys()}
    return slope, derivatives, [low, high]


def qs_loss_with_slope(new, reference, scenario, params, slope_derivatives):
    result = paired_loss(new, reference, scenario, params)
    if not math.isfinite(result["ci_half_db"]):
        return result
    _, groups, weights = samples([reference, new], awgn=False)
    ref, ref_scores = qs_ber_scores(groups, weights, 0)
    cand, cand_scores = qs_ber_scores(groups, weights, 1)
    slope = params["operating_points"]["qs_slope_per_db"]
    loss = result["measured_db"]
    curve_scores = {key: -loss / slope * deriv for key, deriv in slope_derivatives.items()}
    half = Z95 * math.sqrt(sum(
        ((cand_scores.get(key, 0) / cand - ref_scores.get(key, 0) / ref) / slope
         + curve_scores.get(key, 0)) ** 2 for key in ref_scores.keys() | curve_scores.keys()))
    return result | dict(ci_half_db=half, ci_lo=loss - half, ci_hi=loss + half,
                         ci_half_curve_only_db=Z95 * math.sqrt(sum(x*x for x in curve_scores.values())))


def summarize(args):
    params = _load_params()
    rows = []
    for scenario in SCENARIOS:
        awgn = scenario == SCENARIOS[0]
        wide = load_shards(job_id(WIDE, args.rate, scenario))
        floating = load_shards(job_id(FLOAT, args.rate, scenario))
        slope_scores = None
        calibration_ber = None
        if args.rate == 9600:
            wide |= reused_wide(scenario)
            p, curve = n3_curve(params) if awgn else (params, None)
        else:
            edges = [load_shards(job_id(WIDE, args.rate, scenario, offset))
                     for offset in CAL_OFFSETS[not awgn]]
            calibration = low_awgn_curve(params, args.rate, wide, edges) if awgn else low_qs_curve(edges)
            if calibration is None:
                continue
            if awgn:
                p, curve, calibration_ber = calibration
            else:
                slope, slope_scores, calibration_ber = calibration
                p = params | {"operating_points": params["operating_points"] | {"qs_slope_per_db": slope}}
                curve = None

        def measure(new, reference):
            if slope_scores is not None:
                return qs_loss_with_slope(new, reference, scenario, p, slope_scores)
            return paired_loss(new, reference, scenario, p, curve)

        for table in args.tables:
            candidate = load_shards(job_id(table, args.rate, scenario))
            keys = wide.keys() & floating.keys() & candidate.keys()
            if not keys:
                continue
            candidate = {k: candidate[k] for k in keys}
            reference = {k: wide[k] for k in keys}
            float_ref = {k: floating[k] for k in keys}
            # The same inverse and seed set make the wide terms cancel algebraically.
            # Evaluating the end-to-end pair retains the covariance of the two legs.
            wide_loss = measure(candidate, reference)
            offset = measure(reference, float_ref)
            total = measure(candidate, float_ref)
            assert math.isclose(total["measured_db"], wide_loss["measured_db"] + offset["measured_db"],
                                abs_tol=1e-12)
            model = evaluate_noise_model(table_path(table))["scenarios"][scenario] if args.rate == 9600 else None
            predicted = model["total_loss_db"] if model else None
            measured = total["measured_db"]
            half = total["ci_half_db"]
            verdict = ("pass" if measured < 0.4 else "fail") if half <= 0.05 else "pending"
            settled = half <= 0.05 and (total["ci_hi"] < 0.4 or total["ci_lo"] >= 0.4)
            rows.append(dict(table=table, rate=args.rate, scenario=scenario,
                             wide_loss_db=wide_loss["measured_db"], wide_loss_half_db=wide_loss["ci_half_db"],
                             wide_float_offset_db=offset["measured_db"],
                             wide_float_half_db=offset["ci_half_db"], **total,
                             predicted_db=predicted,
                             prediction_feasible=model["feasible"] if model else None,
                             measured_minus_predicted_db=measured - predicted if predicted is not None else None,
                             wide_ber=wide_loss["ref_ber"],
                             slope_per_db=None if awgn else p["operating_points"]["qs_slope_per_db"],
                             calibration_ber=calibration_ber, settled=settled, verdict=verdict))
            print(f"{table:15s} {scenario:10s} {total['shards']:4d} {measured:+.4f} ± {half:.4f} dB "
                  f"[{verdict}] offset {offset['measured_db']:+.4f} ± {offset['ci_half_db']:.4f}", flush=True)
    if rows:
        with (OUT / f"ber_{args.rate}.csv").open("w", newline="") as stream:
            writer = csv.DictWriter(stream, fieldnames=rows[0])
            writer.writeheader()
            writer.writerows(rows)


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("action", choices=("run", "summarize", "sync"))
    cli.add_argument("--tables", nargs="+", choices=TABLES, default=list(TABLES))
    cli.add_argument("--rate", type=int, choices=OP_POINTS, default=9600)
    cli.add_argument("--shards", type=int, nargs=2, default=(65, 18), metavar=("AWGN", "QS"))
    cli.add_argument("--calibration", type=int, nargs=2, default=(32, 8), metavar=("AWGN", "QS"))
    cli.add_argument("--local", type=int, default=14)
    cli.add_argument("--cherry", type=int, default=18)
    cli.add_argument("--skip-reference", action="store_true", help="Schedule candidates only")
    args = cli.parse_args()
    if args.action == "run":
        schedule(args)
    elif args.action == "summarize":
        summarize(args)
    else:
        sync_results()


if __name__ == "__main__":
    main()
