#!/usr/bin/env python3
"""Replay the Viterbi grid on bit-true soft values recorded by n3_worker."""
import argparse
import ctypes
import json
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import numpy as np
from scipy.io import loadmat

N3 = Path(__file__).resolve().parents[3] / "results/link-noise/n3"


def load_decoder(path):
    decoder = ctypes.CDLL(str(path)).n3_vit_replay
    f64 = np.ctypeslib.ndpointer(np.float64, flags="F_CONTIGUOUS")
    u16 = np.ctypeslib.ndpointer(np.uint16)
    u8 = np.ctypeslib.ndpointer(np.uint8, flags="F_CONTIGUOUS")
    decoder.argtypes = [f64, f64, *([ctypes.c_int] * 7), u16,
                        ctypes.POINTER(ctypes.c_uint64), u8]
    decoder.restype = None
    return decoder


def replay(decoder, scenario, ref_path, grid):
    payload = loadmat(ref_path.with_suffix(".mat"))
    soft = np.asfortranarray(payload["soft"], dtype=np.float64)
    bits = np.asfortranarray(payload["bits"], dtype=np.float64)
    ref = json.loads(ref_path.read_text())
    frames = soft.shape[1]
    assert soft.shape == (384, frames) and bits.shape == (184, frames)
    decoded = np.empty((184, frames), dtype=np.uint8, order="F")
    errors = np.empty(frames, dtype=np.uint16)

    def run(vit):
        max_candidate = ctypes.c_uint64()
        assert vit["scale"] == 1 and vit["normalization"] == "minimum"
        decoder(soft, bits, frames, vit["q"], vit["shift"], vit["branchWidth"],
                vit["metricWidth"], vit["depth"], 1, errors, ctypes.byref(max_candidate), decoded)
        return max_candidate.value

    def aggregate():
        return errors.reshape(len(ref["errors"]), -1).sum(axis=1).tolist()

    run(dict(q=13, shift=12, branchWidth=14, metricWidth=20, depth=192,
             scale=1, normalization="minimum"))
    assert aggregate() == ref["errors"], ref_path
    wide_bits = decoded.copy()
    wide_cache = {}
    for name, vit, match_wide_metric in grid:
        output = N3 / "shards" / f"vit_{scenario}_{name}" / ref_path.name
        if output.is_file():
            continue
        key = (vit["q"], vit["shift"], vit["depth"])
        if match_wide_metric and key not in wide_cache:
            run(dict(vit, branchWidth=vit["q"] + 1, metricWidth=20))
            wide_cache[key] = decoded.copy()
        max_candidate = run(vit)
        comparison = wide_cache[key] if match_wide_metric else wide_bits
        result = dict(ref, errors=aggregate(), max_candidate=max_candidate,
                      compared_bits=decoded.size, changed_bits=int(np.count_nonzero(decoded != comparison)))
        output.parent.mkdir(parents=True, exist_ok=True)
        temp = output.with_suffix(".tmp")
        temp.write_text(json.dumps(result) + "\n")
        temp.replace(output)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--processes", type=int, default=1)
    args = parser.parse_args()
    decoder = load_decoder(N3 / "n3_vit_replay.so")
    manifest = json.loads((N3 / "manifest.json").read_text())
    grid = manifest["vit"]
    q_grid = [(name, vit, vit["metricWidth"] < 14) for name, vit in grid.items()]
    for q in (3, 4, 5):
        for shift in (7, 8, 9):
            for metric in range(4, 9):
                name = f"q{q}_s{shift}_m{metric}"
                if name not in grid:
                    q_grid.append((name, dict(grid[f"q{q}_s{shift}"], metricWidth=metric), True))
        for branch in (q - 1, q):
            name = f"q{q}_s8_b{branch}"
            q_grid.append((name, dict(grid[f"q{q}_s8"], branchWidth=branch), True))
    with ThreadPoolExecutor(args.processes) as pool:
        jobs = []
        for scenario in ("awgn_9600", "qs_2_7"):
            for path in sorted((N3 / "shards" / f"n3_ref_{scenario}").glob("*.json")):
                jobs.append(pool.submit(replay, decoder, scenario, path, q_grid))
        for job in jobs:
            job.result()
    print(f"Viterbi replay complete for {len(jobs)} reference shards")


if __name__ == "__main__":
    main()
