#!/usr/bin/env python3
"""Prepare paired N5 saturation experiments with the N3 seeds and reference."""
import argparse
import json
from copy import deepcopy

from gen_n3_jobs import (BASE_PATH, N3, OPERATING_POINTS, OUT_TABLES_PERM,
                         QS_ALLOCATION, REF_PATH, ROOT, SCENARIOS, SHARD_SIZE,
                         set_node)

N5 = N3.with_name("n5")
SEARCH_NODES = tuple("search." + node for node in (
    "input", "despread", "cohAcc", "cohScaled", "sq", "instEnergy",
    "iirDiff", "iirStep", "avgEnergy", "floorSum"))
# Include independent front and energy cuts and two stress points.
SEARCH_INTEGER = (
    (3, 4, 11, 2, 3, 4, 4, 1, 4, 3),
    (2, 3, 10, 1, 2, 2, 2, 0, 2, 1),
    (1, 2,  9, 0, 1, 1, 1, -1, 1, 0),
    (1, 2, 27, 15, 27, 27, 27, 27, 27, 27),
    (1, 2, 11, 2, 3, 4, 4, 1, 4, 3),
    (15, 15, 10, 15, 27, 27, 27, 27, 27, 27),
    (15, 15, 27, 0, 0, 27, 27, 27, 27, 27),
    (15, 15, 27, 15, 27, 27, 0, -2, 4, 3),
)

# Each row retains the indicated N3 fraction formats except for explicit changes.
BOLD = (
    (1, {"pilot.acc": 6, "pilot.hHat": -2, "rake.soft": -3}),
    (2, {"pilot.acc": 6, "pilot.maAcc": 4, "pilot.hHat": -2, "rake.soft": -2}),
    (4, {"pilot.acc": 6, "pilot.hHat": -2, "rake.mrc": -2}),
    (5, {"pilot.acc": 6, "pilot.maAcc": 4, "rake.soft": -2}),
    (7, {"pilot.maAcc": 4, "pilot.hHat": -2, "rake.soft": -3}),
    (8, {"pilot.acc": 6, "pilot.hHat": -2, "rake.soft": -2}),
    (8, {"pilot.shift": 0, "pilot.maAcc": 4, "rake.mrc": -2}),
    (4, {"pilot.acc": 5, "pilot.hHat": -2, "rake.soft": -3}),
    (1, {"pilot.shift": 0, "rake.mrc": -3, "rake.sym": -1}),
    (4, {"pilot.acc": 6, "pilot.hHat": -2, "rake.acc": 5, "rake.soft": -3}),
    (7, {"pilot.acc": 6, "rake.acc": 5, "rake.sym": -1, "rake.soft": -3}),
    (8, {"pilot.shift": 0, "rake.acc": 5, "rake.soft": -3}),
)


def search_table(base, index):
    table = deepcopy(base)
    table["name"] = f"n5_search_{index:02d}"
    for node, integer in zip(SEARCH_NODES, SEARCH_INTEGER[index - 1], strict=True):
        set_node(table, node, integer, table["nodes"][node][1])
    return table


def bold_table(index):
    parent, integers = BOLD[index - 1]
    table = json.loads((OUT_TABLES_PERM / f"n3_add_{parent:02d}.json").read_text())
    table["name"] = f"n5_bold_{index:02d}"
    table["description"] = f"N5 datapath saturation based on N3 add {parent:02d}"
    for node, integer in integers.items():
        set_node(table, node, integer, table["nodes"][node][1])
    return table


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--awgn-shards", type=int, default=65)
    parser.add_argument("--qs-shards", type=int, default=18)
    parser.add_argument("--search-awgn-shards", type=int, default=40)
    parser.add_argument("--search-qs-shards", type=int, default=24)
    args = parser.parse_args()
    (N5 / "tables").mkdir(parents=True, exist_ok=True)
    jobs = []

    def append(job_id, group, scenario, table_path, shards, first_shard=1):
        jobs.append(dict(id=job_id, group=group, scenario=scenario, replay=False,
                         table_path=table_path, shards=shards,
                         first_shard=first_shard, ebno_db=OPERATING_POINTS[scenario]))

    def add_table(table, group, scenarios, counts):
        path = N5 / "tables" / f'{table["name"]}.json'
        staged = path.with_suffix(".tmp")
        staged.write_text(json.dumps(table, indent=2) + "\n")
        staged.replace(path)
        for scenario, count in zip(scenarios, counts, strict=True):
            append(f'{table["name"]}_{scenario}', group, scenario,
                   str(path.relative_to(ROOT)), count)

    base = json.loads(BASE_PATH.read_text())
    for i in range(1, len(SEARCH_INTEGER) + 1):
        awgn_shards, qs_shards = args.search_awgn_shards, args.search_qs_shards
        if i in (2, 3):
            group = "search_stress"
            qs_shards = min(12, qs_shards)
        elif i >= 6:
            group = "search_probe"
            awgn_shards, qs_shards = min(15, awgn_shards), min(12, qs_shards)
        else:
            group = "search"
        add_table(search_table(base, i), group, SCENARIOS[:2], (awgn_shards, qs_shards))

    for i in range(1, len(BOLD) + 1):
        add_table(bold_table(i), "bold", SCENARIOS,
                  (args.awgn_shards, args.qs_shards, args.qs_shards))

    for scenario in SCENARIOS:
        source = N3 / "shards" / f"n3_ref_{scenario}"
        count = max(job["shards"] for job in jobs if job["scenario"] == scenario)
        available = {int(path.stem) for path in source.glob("*.json")}
        missing = next((index for index in range(1, count + 1) if index not in available), count + 1)
        append(f"n5_ref_{scenario}", "ref", scenario, REF_PATH, count, missing)

    (N5 / "manifest.json").write_text(json.dumps(dict(
        jobs=jobs, qs_allocation=QS_ALLOCATION, shard_size=SHARD_SIZE), indent=2) + "\n")


if __name__ == "__main__":
    main()
