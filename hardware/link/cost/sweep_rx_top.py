#!/usr/bin/env python3
"""Run flattened rx_top sky130 synthesis on wide_f1, training (rand_01..25), and holdout_01..25.

Saves results to results/link-rtl/cost/rx_top_sweeps.json (with incremental resume).
"""
import argparse
from concurrent.futures import ThreadPoolExecutor, as_completed
import json
from pathlib import Path
import socket
import sys
import time

COST_DIR = Path(__file__).resolve().parent
ROOT = COST_DIR.parents[2]
WIDTHS_DIR = ROOT / "hardware/link/widths"
RESULTS_DIR = ROOT / "results/link-rtl/cost"

sys.path.insert(0, str(COST_DIR))
from synth_module import synth_module  # noqa: E402


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--jobs", type=int, default=10)
    parser.add_argument("--only", choices=["all", "wide", "train", "holdout"], default="all")
    args = parser.parse_args()

    RESULTS_DIR.mkdir(parents=True, exist_ok=True)
    out_path = RESULTS_DIR / "rx_top_sweeps.json"
    if out_path.exists():
        data = json.loads(out_path.read_text())
    else:
        data = {"host": socket.gethostname(), "wide": {}, "train": {}, "holdout": {}}

    tasks = []
    if args.only in ("all", "wide"):
        wide = json.loads((WIDTHS_DIR / "wide_f1.json").read_text())
        if "wide_f1" not in data["wide"]:
            tasks.append(("wide", wide))
    if args.only in ("all", "train"):
        for p in sorted((WIDTHS_DIR / "random").glob("rand_*.json")):
            cfg = json.loads(p.read_text())
            if cfg["name"] not in data["train"]:
                tasks.append(("train", cfg))
    if args.only in ("all", "holdout"):
        for p in sorted((WIDTHS_DIR / "holdout").glob("holdout_*.json")):
            cfg = json.loads(p.read_text())
            if cfg["name"] not in data["holdout"]:
                tasks.append(("holdout", cfg))

    if not tasks:
        print("All requested rx_top syntheses already cached in", out_path)
        return

    print(f"Running {len(tasks)} flattened rx_top syntheses on {socket.gethostname()} (jobs={args.jobs})...", flush=True)
    t0 = time.time()
    done = 0
    with ThreadPoolExecutor(max_workers=args.jobs) as pool:
        futs = {pool.submit(synth_module, "rx_top", cfg): (bucket, cfg) for bucket, cfg in tasks}
        for fut in as_completed(futs):
            bucket, cfg = futs[fut]
            res = fut.result()
            data[bucket][cfg["name"]] = res
            done += 1
            out_path.write_text(json.dumps(data, indent=2) + "\n")
            print(
                f"  [{done:2d}/{len(tasks)}] {bucket:<7s} {cfg['name']:<12s}: "
                f"logic={res['logic_area']:10.2f} um^2 | mem_bits={res['resources']['inferred_mem_bits']:6d} | "
                f"elapsed={time.time()-t0:.0f}s",
                flush=True,
            )

    print(f"Done in {time.time()-t0:.1f}s. Saved {out_path}")


if __name__ == "__main__":
    main()
