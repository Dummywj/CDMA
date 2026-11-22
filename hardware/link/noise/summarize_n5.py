#!/usr/bin/env python3
"""Summarize paired N5 measurements and propose extra shards for tight CIs."""
import argparse
import csv
import json
import math

from gen_n5_jobs import N3, N5, ROOT, SCENARIOS, SEARCH_NODES
from link_noise_model import _load_params, _normalized_rail, evaluate_noise_model
from summarize_n3 import (awgn_curve_influences, paired_loss, read_shards,
                          summarize_reference_curve, with_n3_awgn_curve)


def read_n5_shards(identifier):
    return {int(path.stem): json.loads(path.read_text())
            for path in sorted((N5 / "shards" / identifier).glob("*.json"))}


def search_profiles(rows, peaks):
    """Export paired upper bounds for completed, precise calibration profiles."""
    by_table = {}
    for row in rows:
        if (row["group"] in ("search", "search_probe") and row["precise"]
                and row["shards"] >= row["target_shards"]):
            identifier = row["id"].removesuffix("_" + row["scenario"])
            by_table.setdefault(identifier, {})[row["scenario"]] = max(0.0, row["ci_hi"])
    envelope = [0.0, 0.0]
    profiles = []
    for identifier, bounds in sorted(by_table.items()):
        if not all(scenario in bounds for scenario in SCENARIOS[:2]):
            continue
        table = json.loads((N5 / "tables" / f"{identifier}.json").read_text())
        target = table["agc"]["targetPower"]
        nodes = table["nodes"]
        envelope = [max(previous, bounds[scenario])
                    for previous, scenario in zip(envelope, SCENARIOS[:2], strict=True)]
        # Within the observed envelope, a wide stage can use any rail
        # covering that peak. Keep the measured rails of the clipped stages.
        rails = {node: min(_normalized_rail(nodes[node], node, target),
                           max(peaks[node]["awgn"], peaks[node]["qs"]))
                 for node in SEARCH_NODES}
        profiles.append(dict(table=identifier, min_fraction=min(nodes[node][1] for node in SEARCH_NODES),
                             rails=rails,
                             upper_db=[math.ceil(value * 1e5) / 1e5 for value in envelope]))
    return profiles


def datapath_rails(rows, jobs, limits):
    """Extend the N1–N4 rail limits only using measured N5 scenario legs."""
    rails = {node: list(pair) for node, pair in limits.items()}
    for row in rows:
        if row["group"] != "bold" or not row["precise"] or row["shards"] < row["target_shards"]:
            continue
        table = json.loads((ROOT / jobs[row["id"]]["table_path"]).read_text())
        col = int(row["scenario"] != SCENARIOS[0])
        target = table["agc"]["targetPower"]
        for node, pair in rails.items():
            pair[col] = min(pair[col], _normalized_rail(table["nodes"][node], node, target))
    return rails


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--extend", action="store_true",
                        help="Size a subsequent batch using the observed paired variance")
    args = parser.parse_args()
    manifest = json.loads((N5 / "manifest.json").read_text())
    n3_refs = {scenario: read_shards(f"n3_ref_{scenario}") for scenario in SCENARIOS}
    refs = {scenario: n3_refs[scenario] | read_n5_shards(f"n5_ref_{scenario}")
            for scenario in SCENARIOS}
    n3_manifest = json.loads((N3 / "manifest.json").read_text())
    points, curve_samples = summarize_reference_curve(n3_manifest, n3_refs)
    params = _load_params()
    curve = awgn_curve_influences(params, points, curve_samples)
    loss_params = with_n3_awgn_curve(params, points)

    rows = []
    for job in manifest["jobs"]:
        scenario = job["scenario"]
        if job["group"] == "ref":
            continue
        measurements = read_n5_shards(job["id"])
        stats = paired_loss(measurements, refs[scenario], scenario, loss_params, curve)
        if stats is None:
            continue
        prediction = evaluate_noise_model(ROOT / job["table_path"])["scenarios"][scenario]
        remainder = stats["measured_db"] - prediction["total_loss_db"]
        precise = stats["ci_half_db"] <= 0.05
        rows.append(dict(id=job["id"], group=job["group"], scenario=scenario,
                         target_shards=job["shards"], **stats,
                         predicted_db=prediction["total_loss_db"], under_db=remainder,
                         feasible=prediction["feasible"], precise=precise))
        if (args.extend and job["group"] in ("bold", "search") and not precise
                and math.isfinite(stats["ci_half_fixed_curve_db"])):
            target = 0.047**2 - stats["ci_half_curve_only_db"]**2
            if target > 0:
                count = math.ceil(stats["shards"] * stats["ci_half_fixed_curve_db"]**2 / target)
                job["shards"] = max(job["shards"], count)

    if rows:
        with (N5 / "summary.csv").open("w") as file:
            writer = csv.DictWriter(file, fieldnames=rows[0])
            writer.writeheader()
            writer.writerows(rows)
    prof = search_profiles(rows, params["node_ref_peaks"])
    (N5 / "search_profiles.json").write_text(json.dumps(prof, indent=2) + "\n")
    jobs = {job["id"]: job for job in manifest["jobs"]}
    rails = datapath_rails(rows, jobs, params["datapath_clip_rails"])
    (N5 / "datapath_clip_rails.json").write_text(json.dumps(rails, indent=2) + "\n")
    if args.extend:
        for job in manifest["jobs"]:
            if job["group"] == "ref":
                job["shards"] = max(job["shards"], *(other["shards"] for other in manifest["jobs"]
                                      if other["scenario"] == job["scenario"]))
        (N5 / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
    for row in rows:
        print(f'{row["id"]:30} {row["shards"]:>3}/{row["target_shards"]:<3} '
              f'{row["measured_db"]:+.4f} ± {row["ci_half_db"]:.4f} dB '
              f'pred {row["predicted_db"]:.4f} under {row["under_db"]:+.4f}')


if __name__ == "__main__":
    main()
