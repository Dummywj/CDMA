#!/usr/bin/env python3
"""Generate the simulation manifest that verifies the bisected width tables.

Each hardware/link/widths/bisect_*.json candidate is simulated in all three
scenarios. Tables are renamed after their file stem because the bisect
refinements share the internal name of their parent. Reference jobs continue
from the existing N3 reference shards rather than re-simulating them.
"""

import argparse
import json

from gen_n3_jobs import (N3, OPERATING_POINTS, QS_ALLOCATION, REF_PATH, ROOT,
                         SCENARIOS, SHARD_SIZE)

BISECT = N3.with_name("bisect")
WIDTHS = ROOT / "hardware" / "link" / "widths"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--awgn-shards", type=int, default=65)
    parser.add_argument("--qs-shards", type=int, default=18)
    parser.add_argument("tables", nargs="*", help="Width tables (default: widths/bisect_*.json)")
    args = parser.parse_args()
    sources = [ROOT / p if not str(p).startswith("/") else p for p in args.tables] \
        or sorted(WIDTHS.glob("bisect_*.json"))
    assert sources, "no bisect tables found"
    (BISECT / "tables").mkdir(parents=True, exist_ok=True)
    jobs = []

    def append(job_id, group, scenario, table_path, shards, first_shard=1):
        jobs.append(dict(id=job_id, group=group, scenario=scenario, replay=False,
                         table_path=table_path, shards=shards,
                         first_shard=first_shard, ebno_db=OPERATING_POINTS[scenario]))

    counts = (args.awgn_shards, args.qs_shards, args.qs_shards)
    names = set()
    for source in sources:
        table = json.loads(source.read_text())
        table["name"] = source.stem
        assert table["name"] not in names, f"duplicate table {source.stem}"
        names.add(table["name"])
        path = BISECT / "tables" / f"{source.stem}.json"
        staged = path.with_suffix(".tmp")
        staged.write_text(json.dumps(table, indent=2) + "\n")
        staged.replace(path)
        for scenario, count in zip(SCENARIOS, counts, strict=True):
            append(f"{source.stem}_{scenario}", "bisect", scenario,
                   str(path.relative_to(ROOT)), count)

    for scenario in SCENARIOS:
        source = N3 / "shards" / f"n3_ref_{scenario}"
        count = max(job["shards"] for job in jobs if job["scenario"] == scenario)
        available = {int(p.stem) for p in source.glob("*.json")}
        missing = next((i for i in range(1, count + 1) if i not in available), count + 1)
        append(f"bisect_ref_{scenario}", "ref", scenario, REF_PATH, count, missing)

    (BISECT / "manifest.json").write_text(json.dumps(dict(
        jobs=jobs, qs_allocation=QS_ALLOCATION, shard_size=SHARD_SIZE), indent=2) + "\n")
    print(f"{len(jobs)} jobs ({len(sources)} tables) -> {BISECT / 'manifest.json'}")


if __name__ == "__main__":
    main()
