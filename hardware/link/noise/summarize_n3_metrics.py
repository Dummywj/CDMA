#!/usr/bin/env python3
"""Report incremental decoder-width loss against identical soft scaling."""
import csv
import json

from gen_n3_jobs import N3, SCENARIOS
from link_noise_model import _load_params
from summarize_n3 import paired_loss, read_shards


def observed_bound(rows):
    """First sampled width at which every tested wider width also agrees."""
    last_failure = max((row["width"] for row in rows if row["changed"]), default=0)
    return min((row["width"] for row in rows if row["width"] > last_failure), default=None)


def main():
    params = _load_params()
    rows = []
    for scenario in SCENARIOS[:2]:
        for q in (3, 4, 5):
            for shift in (7, 8, 9):
                prefix = f"vit_{scenario}_q{q}_s{shift}"
                ref = read_shards(prefix)
                widths = [("metric", width, f"m{width}") for width in range(4, 9)]
                if shift == 8:
                    widths.extend(("branch", width, f"b{width}") for width in (q - 1, q))
                for field, width, suffix in widths:
                    data = read_shards(f"{prefix}_{suffix}")
                    row = paired_loss(data, ref, scenario, params)
                    if not row:
                        continue
                    paired = [data[key] for key in sorted(data.keys() & ref.keys())]
                    changes = sum(shard["changed_bits"] for shard in paired)
                    compared = sum(shard["compared_bits"] for shard in paired)
                    observed = max(ref[key]["max_candidate"] for key in data.keys() & ref.keys())
                    guaranteed = (18 * (2 ** q - 1)).bit_length()
                    rows.append(dict(scenario=scenario, q=q, shift=shift, field=field, width=width,
                                     changed=changes, compared=compared, raw_max=observed,
                                     guaranteed_metric_width=guaranteed, **row))
    if rows:
        with (N3 / "metric_width.csv").open("w") as output:
            writer = csv.DictWriter(output, fieldnames=rows[0])
            writer.writeheader()
            writer.writerows(rows)
    for scenario in SCENARIOS[:2]:
        print(scenario)
        for q in (3, 4, 5):
            for shift in (7, 8, 9):
                subset = [r for r in rows if r["scenario"] == scenario and r["q"] == q
                          and r["shift"] == shift and r["field"] == "metric"]
                if subset:
                    bound = observed_bound(subset)
                    print(q, shift, subset[0]["size"], bound, subset[0]["raw_max"])
    bounds = {}
    for q in (3, 4, 5):
        for shift in (7, 8, 9):
            cells = [[row for row in rows if row["scenario"] == scenario and row["q"] == q
                      and row["shift"] == shift and row["field"] == "metric"]
                     for scenario in SCENARIOS[:2]]
            estimates = [observed_bound(cell) for cell in cells]
            if all(bound is not None for bound in estimates):
                bounds[f"q{q}_s{shift}"] = max(estimates)
    (N3 / "metric_width_bounds.json").write_text(json.dumps(bounds, indent=2) + "\n")


if __name__ == "__main__":
    main()
