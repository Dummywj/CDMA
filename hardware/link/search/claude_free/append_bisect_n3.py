"""Append bisect-table full-link jobs to the N3 manifest (idempotent).

gen_n3_jobs.py rewrites the manifest from scratch, so rerun this after it.
"""
import argparse
import json
import math
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
MANIFEST = ROOT / "results/link-noise/n3/manifest.json"
TABLE = "results/link-search/bisect/bisect.json"
SCENARIOS = ("awgn_9600", "qs_2_7", "qs_2_7p5")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--dry-run", action="store_true")
    args = parser.parse_args()
    manifest = json.loads(MANIFEST.read_text())
    jobs = manifest["jobs"]
    shard_size = manifest["shard_size"]
    refs = {j["scenario"]: j for j in jobs if j["group"] == "ref"}
    existing = {j["id"] for j in jobs}
    added = []
    for scenario in SCENARIOS:
        job_id = f"n3_bisect_{scenario}"
        if job_id in existing:
            continue
        # Same sizing rule as the operating-region ('add') jobs.
        estimate = max(j["estimate"] for j in jobs
                       if j["group"] == "add" and j["scenario"] == scenario)
        job = dict(id=job_id, group="bisect", scenario=scenario, table_path=TABLE,
                   estimate=estimate, replay=False, ebno_db=refs[scenario]["ebno_db"],
                   shards=math.ceil(estimate / shard_size[scenario]))
        added.append(job)
    for job in added:
        print(job)
    if not args.dry_run and added:
        jobs.extend(added)
        MANIFEST.write_text(json.dumps(manifest, indent=2) + "\n")
    print(f"{len(added)} bisect jobs {'would be ' if args.dry_run else ''}added")


if __name__ == "__main__":
    main()
