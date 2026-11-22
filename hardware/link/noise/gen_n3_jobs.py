#!/usr/bin/env python3
"""Build the fixed-sample N3 measurement manifest and proposed search tables."""
import argparse
import copy
import csv
import json
import math
import random
from pathlib import Path

from gen_n2_tables import BASE_PATH, OUT_DIR, OUT_TABLES_PERM, ROOT, set_node
from link_noise_model import evaluate_noise_model

SCENARIOS = ("awgn_9600", "qs_2_7", "qs_2_7p5")
N3 = OUT_DIR / "n3"
REF_PATH = str(BASE_PATH.relative_to(ROOT))
# A shard has 200 measured AWGN frames, or 34 independent QS calls.
QS_ALLOCATION = (2, 3, 4, 6, 7, 5, 4, 3)
SHARD_SIZE = {SCENARIOS[0]: 200, **dict.fromkeys(SCENARIOS[1:], sum(QS_ALLOCATION))}
OPERATING_POINTS = dict(zip(SCENARIOS, (2.512, 15.167, 15.184), strict=True))


def old_sample_count(row):
    half_width = (float(row["ci_hi"]) - float(row["ci_lo"])) / 2
    return int(row["size"]) * (half_width / 0.05) ** 2


def operating_tables(base):
    """Balance both bias groups and spread the designs over three loss bands."""
    rng = random.Random(20261121)
    tables = []
    for lower, upper in ((0.15, 0.24), (0.24, 0.34), (0.34, 0.50)):
        for biased in (False, True):
            for _ in range(2):
                for _ in range(20000):
                    table = copy.deepcopy(base)
                    table["agc"]["targetPower"] = rng.choice((0.75, 1.0, 1.25))
                    adc = rng.choice((4, 5, 6))
                    table["nodes"]["adc.out"] = [adc + 2, adc]
                    coef = rng.choice((5, 6, 7))
                    set_node(table, "mf.coef", 0, coef)
                    finger = rng.choice((3, 4, 5)) if biased else rng.choice((2, 3, 4))
                    despread = finger - rng.choice((1, 1, 2)) if biased else finger
                    widths = {
                        "mf.input": (3, max(finger, adc)),
                        "mf.product": (2, rng.choice((5, 6, 7))),
                        "mf.out": (3, finger),
                        "finger.input": (3, finger),
                        "finger.despread": (4, despread),
                        "pilot.acc": (8, despread),
                        "pilot.shift": (2, rng.choice((3, 4, 5))),
                        "pilot.hHat": (0, rng.choice((5, 6, 7))),
                        "rake.acc": (7, despread),
                        "rake.shift": (2, rng.choice((4, 5, 6))),
                        "rake.sym": (1, rng.choice((5, 6, 7))),
                        "rake.weighted": (0, rng.choice((9, 10))),
                        "rake.mrc": (1, rng.choice((9, 10))),
                        "rake.soft": (1, rng.choice((8, 9, 10))),
                    }
                    widths["mf.acc"] = (4, widths["mf.product"][1])
                    pilot = rng.choice((3, 4, 5))
                    widths["pilot.sym"] = (1, pilot)
                    widths["pilot.maAcc"] = (7, pilot)
                    for node, (integer, fraction) in widths.items():
                        set_node(table, node, integer, fraction)
                    q = rng.choice((4, 5, 6, 7))
                    shift = rng.choice((7, 8, 9))
                    table["vit"].update(q=q, shift=shift, branchWidth=q + 1,
                                        metricWidth=q + 5, depth=rng.choice((48, 64, 96, 192)))
                    pred = evaluate_noise_model(table)
                    losses = [pred["scenarios"][s]["total_loss_db"] for s in SCENARIOS]
                    if (pred["feasible"] and all(0.15 <= loss <= 0.50 for loss in losses)
                            and lower <= sum(losses) / len(losses) < upper):
                        index = len(tables) + 1
                        table["name"] = f"n3_add_{index:02d}"
                        table["description"] = (
                            f"N3 operating-region table, {'with' if biased else 'without'} "
                            "coherent DC rounding bias, "
                            f"{'training' if index % 2 else 'held-out'} assignment"
                        )
                        tables.append((table, biased, losses))
                        break
                else:
                    raise RuntimeError(f"No feasible table in mean loss band {lower}–{upper}, {biased=}")
    return tables


def pilot_correlation_probes(base, designs, directory):
    """Isolate hHat precision inside the two operating tables with F=5."""
    for design in designs:
        if design["nodes"]["pilot.hHat"][1] != 5:
            continue
        table = copy.deepcopy(design)
        identifier = design["name"].replace("n3_add", "n3_probe_wide_hhat")
        table["name"] = identifier
        table["nodes"]["pilot.hHat"] = base["nodes"]["pilot.hHat"]
        path = directory / f"{identifier}.json"
        path.write_text(json.dumps(table, indent=2) + "\n")
        yield dict(id=identifier, group="probe", scenario=SCENARIOS[1],
                   table_path=str(path.relative_to(ROOT)), estimate=3 * SHARD_SIZE[SCENARIOS[1]],
                   replay=False, pair_id=f'{design["name"]}_{SCENARIOS[1]}')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--curve-frames", type=int, default=4800,
                        help="Counted wide-fixed frames at each AWGN side point")
    args = parser.parse_args()
    if args.curve_frames < 4800:
        parser.error("The AWGN side points require at least 4800 frames")
    N3.mkdir(parents=True, exist_ok=True)
    base = json.loads(BASE_PATH.read_text())
    n2 = json.loads((OUT_DIR / "n2_manifest.json").read_text())
    old_jobs = {job["id"]: job for job in n2["jobs"]}
    with (OUT_DIR / "n2_summary.csv").open() as source:
        rows = list(csv.DictReader(source))
    jobs = []
    vit_grid = {}
    rerun = [row for row in rows if any(
        0.03 <= float(row[key]) <= 0.6 for key in ("pred_db", "meas_db"))]
    for row in rerun:
        scenario = row["scenario"]
        job = old_jobs[row["id"]]
        size = max(old_sample_count(row), 1200 if scenario == SCENARIOS[0] else 114)
        if row["group"] == "n2c_vit":
            vit_grid[row["id"]] = json.loads((ROOT / job["table_path"]).read_text())["vit"]
        jobs.append(dict(id=row["id"], group="rerun", scenario=scenario,
                         table_path=job["table_path"], estimate=size,
                         replay=row["group"] == "n2c_vit"))

    # Use N2 losses near the new design window for full-link sample estimates.
    estimates = {}
    for scenario in SCENARIOS:
        estimates[scenario] = max(old_sample_count(row) for row in rerun
                                  if row["scenario"] == scenario and row["group"] == "n2e_additivity")
    existing = sorted(OUT_TABLES_PERM.glob("n3_add_*.json"))
    if existing:
        if len(existing) != 12:
            raise RuntimeError("The N3 operating-region table set is incomplete")
        designs = [json.loads(path.read_text()) for path in existing]
    else:
        designs = [table for table, _, _ in operating_tables(base)]
    for table in designs:
        path = OUT_TABLES_PERM / f"{table['name']}.json"
        if not path.is_file():
            path.write_text(json.dumps(table, indent=2) + "\n")
        scenarios = evaluate_noise_model(table)["scenarios"]
        print(table["name"], [scenarios[s]["total_loss_db"] for s in SCENARIOS], table["vit"])
        for scenario in SCENARIOS:
            jobs.append(dict(id=f"{table['name']}_{scenario}", group="add", scenario=scenario,
                             table_path=str(path.relative_to(ROOT)), estimate=estimates[scenario],
                             replay=False))

    custom = N3 / "tables"
    custom.mkdir(exist_ok=True)
    for scenario in SCENARIOS[:2]:
        for fraction in (1, 2, 3, 4):
            if scenario == SCENARIOS[0] and fraction == 2:
                continue
            table = copy.deepcopy(base)
            identifier = f"n3_pilot_f{fraction}_{scenario}"
            table["name"] = identifier
            set_node(table, "pilot.sym", 16, fraction)
            path = custom / f"{identifier}.json"
            path.write_text(json.dumps(table, indent=2) + "\n")
            jobs.append(dict(id=identifier, group="pilot", scenario=scenario,
                             table_path=str(path.relative_to(ROOT)), estimate=estimates[scenario],
                             replay=False))

    jobs.extend(pilot_correlation_probes(base, designs, custom))

    # Decode all isolated Viterbi settings from a common upstream wide-fixed run.
    def add_vit(name, **overrides):
        vit_grid[name] = base["vit"] | overrides

    for q in (3, 4, 5):
        for shift in (6, 7, 8, 9):
            add_vit(f"q{q}_s{shift}", q=q, shift=shift, branchWidth=q + 1)
        for metric in range(4, 9):
            add_vit(f"q{q}_s8_m{metric}", q=q, shift=8, branchWidth=q + 1,
                    metricWidth=metric)
    for traceback in (32, 48, 64, 96):
        add_vit(f"depth_{traceback}", depth=traceback)

    for scenario in SCENARIOS[:2]:
        target = max(estimates[scenario], max(job["estimate"] for job in jobs
                     if job["scenario"] == scenario and job["replay"]) if scenario == SCENARIOS[0] else 0)
        jobs.append(dict(id=f"n3_vit_{scenario}", group="vit", scenario=scenario,
                         table_path=REF_PATH, estimate=target, replay=True))
    for scenario in SCENARIOS:
        target = max(job["estimate"] for job in jobs if job["scenario"] == scenario)
        jobs.append(dict(id=f"n3_ref_{scenario}", group="ref", scenario=scenario,
                         table_path=REF_PATH, estimate=target, replay=False))

    # An independent wide-fixed curve checks the slope used to convert BER
    # into dB. Keep the main 2.512 dB comparison paired to its fixed seeds.
    for db, key in ((2.10, "2p10"), (2.30, "2p30"), (2.70, "2p70")):
        jobs.append(dict(id=f"n3_curve_{key}", group="curve", scenario=SCENARIOS[0],
                         table_path=REF_PATH, estimate=args.curve_frames, ebno_db=db, replay=False))
    for job in jobs:
        job.setdefault("ebno_db", OPERATING_POINTS[job["scenario"]])
        job["shards"] = math.ceil(job["estimate"] / SHARD_SIZE[job["scenario"]])
    manifest = dict(jobs=jobs, vit=vit_grid, qs_allocation=QS_ALLOCATION,
                    shard_size=SHARD_SIZE)
    (N3 / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
    print(f"{len(rerun)} N2 reruns, {len(jobs)} logical jobs including references/cache, "
          f"{sum(job['shards'] for job in jobs if not job['replay'])} simulation shards")
    for scenario in SCENARIOS:
        selected = [job for job in jobs if job["scenario"] == scenario
                    and not job["replay"]]
        print(scenario, sum(job["shards"] * SHARD_SIZE[scenario] for job in selected),
              "frames" if scenario == SCENARIOS[0] else "calls")


if __name__ == "__main__":
    main()
