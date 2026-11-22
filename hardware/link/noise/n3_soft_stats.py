#!/usr/bin/env python3
"""Measure paired soft-value moments and isolate receiver/decoder interactions."""
import ctypes
import csv
import json
from pathlib import Path

import numpy as np
from scipy.io import loadmat

from replay_n3 import load_decoder

ROOT = Path(__file__).resolve().parents[3]
N3 = ROOT / "results/link-noise/n3"


def code_signs(bits):
    parity = np.array([bin(word).count("1") % 2 for word in range(512)])
    state = np.zeros(bits.shape[1], dtype=int)
    polarity = np.empty((384, bits.shape[1]))
    for step in range(192):
        symbol = bits[step].astype(int) if step < bits.shape[0] else 0
        register = state + 256 * symbol
        polarity[2 * step] = 1 - 2 * parity[register & 0o753]
        polarity[2 * step + 1] = 1 - 2 * parity[register & 0o561]
        state = register // 2
    return polarity


def fit(soft, signs):
    positive = soft[signs > 0].mean()
    negative = soft[signs < 0].mean()
    signal = (positive - negative) / 2
    dc = (positive + negative) / 2
    noise = (soft - dc) / signal - signs
    return signal, dc, noise


def diagnostics(reference, measured, signs):
    ref_signal, ref_dc, ref_noise = fit(reference, signs)
    signal, dc, noise = fit(measured, signs)
    difference = noise - ref_noise
    ref_var = np.mean(ref_noise ** 2)
    var = np.mean(noise ** 2)
    difference_var = np.mean(difference ** 2)
    twice_covariance = 2 * np.mean(ref_noise * difference)
    return dict(
        mu=float(signal), dc=float(dc), sigma=float(np.sqrt(var) * signal),
        ref_mu=float(ref_signal), ref_dc=float(ref_dc), ref_sigma=float(np.sqrt(ref_var) * ref_signal),
        normalized_delta_var=float(difference_var / ref_var),
        normalized_twice_covariance=float(twice_covariance / ref_var),
        moment_loss_db=float(10 * np.log10(var / ref_var)),
    )


def decoder_ablation(decoder, reference, measured, bits, wide, candidate, ref, observed):
    frames = bits.shape[1]
    bits = np.asfortranarray(bits, dtype=np.float64)
    decoded = np.empty((184, frames), dtype=np.uint8, order="F")
    errors = np.empty(frames, dtype=np.uint16)

    def decode(soft, vit):
        assert vit["normalization"] == "minimum" and vit["scale"] == 1
        max_candidate = ctypes.c_uint64()
        decoder(soft, bits, frames, vit["q"], vit["shift"], vit["branchWidth"],
                vit["metricWidth"], vit["depth"], 1, errors, ctypes.byref(max_candidate), decoded)
        return errors.reshape(len(ref["errors"]), -1).sum(axis=1).tolist()

    reference = np.asfortranarray(reference, dtype=np.float64)
    measured = np.asfortranarray(measured, dtype=np.float64)
    assert decode(measured, candidate) == observed["errors"]
    assert decode(reference, wide) == ref["errors"]
    return dict(reference=ref["errors"], measured=observed["errors"],
                wide_soft_candidate_vit=decode(reference, candidate),
                candidate_soft_wide_vit=decode(measured, wide),
                candidate_soft_full_traceback=decode(measured, dict(candidate, depth=wide["depth"])),
                bits=ref["bits"], stratum=ref.get("stratum"), weights=ref.get("weights"))


def main():
    manifest = json.loads((N3 / "manifest.json").read_text())
    refs = {}
    rows = []
    ablations = {}
    decoder = load_decoder(N3 / "n3_vit_replay.so")
    wide = json.loads((ROOT / "hardware/link/widths/wide_f1.json").read_text())["vit"]
    for job in manifest["jobs"]:
        if job["replay"] or job["group"] in ("ref", "curve"):
            continue
        scenario = job["scenario"]
        source = N3 / "shards" / job["id"] / "00001.mat"
        ref_path = N3 / "shards" / f"n3_ref_{scenario}" / source.name
        if not source.exists() or not ref_path.exists():
            continue
        if scenario not in refs:
            ref = loadmat(ref_path)
            refs[scenario] = ref["soft"], ref["bits"], code_signs(ref["bits"])
        reference, bits, signs = refs[scenario]
        measured = loadmat(source)
        assert np.array_equal(bits, measured["bits"]), source
        measured = measured["soft"]
        ref = json.loads(ref_path.with_suffix(".json").read_text())
        if job["group"] == "add":
            candidate = json.loads((ROOT / job["table_path"]).read_text())["vit"]
            observed = json.loads(source.with_suffix(".json").read_text())
            ablations[job["id"]] = decoder_ablation(
                decoder, reference, measured, bits, wide, candidate, ref, observed)
        if scenario == "awgn_9600":
            groups = [(0, slice(None))]
        else:
            frames = measured.shape[1] // len(ref["stratum"])
            groups = [(index, slice(index * frames, (index + 1) * frames))
                      for index in range(len(ref["stratum"]))]
        for index, part in groups:
            if np.any(measured[:, part]) and np.any(reference[:, part]):
                stats = diagnostics(reference[:, part], measured[:, part], signs[:, part])
                rows.append(dict(id=job["id"], scenario=scenario, call=index + 1, **stats))
    if rows:
        with (N3 / "soft_stats.csv").open("w") as file:
            writer = csv.DictWriter(file, fieldnames=rows[0])
            writer.writeheader()
            writer.writerows(rows)
    (N3 / "soft_ablation.json").write_text(json.dumps(ablations) + "\n")
    print(f"{len(rows)} paired diagnostic records")


if __name__ == "__main__":
    main()
