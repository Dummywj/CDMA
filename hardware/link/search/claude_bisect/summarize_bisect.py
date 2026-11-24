#!/usr/bin/env python3
"""Summarize paired bisect measurements and propose extra shards for tight CIs."""
import argparse
import csv
import json
import math

from gen_bisect_jobs import BISECT
from gen_n3_jobs import N3, ROOT, SCENARIOS
from link_noise_model import _load_params, evaluate_noise_model
from summarize_n3 import (awgn_curve_influences, paired_loss, read_shards,
                          summarize_reference_curve, with_n3_awgn_curve)

CI_TARGET_DB = 0.05


def read_bisect_shards(identifier):
    return {int(path.stem): json.loads(path.read_text())
            for path in sorted((BISECT / "shards" / identifier).glob("*.json"))}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--extend", action="store_true",
                        help="Size a subsequent batch using the observed paired variance")
    args = parser.parse_args()
    manifest = json.loads((BISECT / "manifest.json").read_text())
    n3_refs = {scenario: read_shards(f"n3_ref_{scenario}") for scenario in SCENARIOS}
    # Bisect reference jobs continue the N3 reference runs from the first missing shard.
    refs = {scenario: n3_refs[scenario] | read_bisect_shards(f"bisect_ref_{scenario}")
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
        stats = paired_loss(read_bisect_shards(job["id"]), refs[scenario], scenario,
                            loss_params, curve)
        if stats is None:
            continue
        prediction = evaluate_noise_model(ROOT / job["table_path"])["scenarios"][scenario]
        precise = stats["ci_half_db"] <= CI_TARGET_DB
        rows.append(dict(id=job["id"], group=job["group"], scenario=scenario,
                         target_shards=job["shards"], **stats,
                         predicted_db=prediction["total_loss_db"],
                         under_db=stats["measured_db"] - prediction["total_loss_db"],
                         feasible=prediction["feasible"], precise=precise))
        if (args.extend and not precise
                and math.isfinite(stats["ci_half_fixed_curve_db"])):
            target = 0.047**2 - stats["ci_half_curve_only_db"]**2
            if target > 0:
                count = math.ceil(stats["shards"] * stats["ci_half_fixed_curve_db"]**2 / target)
                job["shards"] = max(job["shards"], count)

    if rows:
        with (BISECT / "summary.csv").open("w") as file:
            writer = csv.DictWriter(file, fieldnames=rows[0])
            writer.writeheader()
            writer.writerows(rows)
    if args.extend:
        for job in manifest["jobs"]:
            if job["group"] == "ref":
                job["shards"] = max(job["shards"], *(other["shards"] for other in manifest["jobs"]
                                                     if other["scenario"] == job["scenario"]))
        (BISECT / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
    for row in rows:
        print(f'{row["id"]:34} {row["shards"]:>3}/{row["target_shards"]:<3} '
              f'{row["measured_db"]:+.4f} ± {row["ci_half_db"]:.4f} dB '
              f'pred {row["predicted_db"]:.4f} under {row["under_db"]:+.4f}'
              f'{"" if row["feasible"] else "  INFEASIBLE"}')


if __name__ == "__main__":
    main()
