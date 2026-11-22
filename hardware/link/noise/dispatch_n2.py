#!/usr/bin/env python3
"""LPT bin-pack the 150 N2 jobs across 18 cherry-server + 8 cherry-lite workers."""
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
MANIFEST = ROOT / "results" / "link-noise" / "n2_manifest.json"
MEAS_DIR = ROOT / "results" / "link-noise" / "meas"


def est_frames(job: dict) -> int:
    if job["scenario"] == "awgn_9600":
        return int(job["size"]) + 5 * (int(job["size"]) // 200)
    if int(job["size"]) == 90:
        return 90 * 15
    return 114 * 17


def main() -> None:
    jobs = json.loads(MANIFEST.read_text())["jobs"]
    pending = []
    for idx, j in enumerate(jobs, 1):
        if (MEAS_DIR / f"{j['id']}.mat").exists():
            continue
        pending.append((est_frames(j), idx, j["id"]))
    pending.sort(reverse=True)

    # 18 cherry-server workers + 8 cherry-lite workers = 26 workers
    # Assume similar per-core speed (0.43 s/frame)
    n_cherry = 18
    n_local = 8
    n_tot = n_cherry + n_local
    loads = [0] * n_tot
    bins = [[] for _ in range(n_tot)]

    for cost, idx, _ in pending:
        b = min(range(n_tot), key=lambda i: loads[i])
        bins[b].append(idx)
        loads[b] += cost

    out = {
        "cherry_bins": bins[:n_cherry],
        "local_bins": bins[n_cherry:],
        "cherry_loads": loads[:n_cherry],
        "local_loads": loads[n_cherry:],
    }
    plan_path = ROOT / "results" / "link-noise" / "n2_dispatch.json"
    plan_path.write_text(json.dumps(out, indent=2) + "\n")
    print(f"Pending jobs: {len(pending)} / {len(jobs)}")
    print(f"Max worker load: {max(loads)} frames (~{max(loads)*0.43/60:.1f} min at 0.43s/frame)")
    print(f"Min worker load: {min(loads)} frames")
    print(f"Cherry total jobs: {sum(len(b) for b in bins[:n_cherry])}, Local total jobs: {sum(len(b) for b in bins[n_cherry:])}")


if __name__ == "__main__":
    main()
