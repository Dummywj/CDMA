#!/usr/bin/env python3
"""Generate all Phase N2 measurement width tables and job manifest.

Tables are written under hardware/link/noise/tables/ (committed only for the
10 additivity tables if desired; transient sweep tables stay in results/link-noise/tables/).
"""
import copy
import json
import random
from pathlib import Path

from link_noise_model import evaluate_noise_model

ROOT = Path(__file__).resolve().parents[3]
BASE_PATH = ROOT / "hardware" / "link" / "widths" / "wide_f1.json"
OUT_TABLES_PERM = ROOT / "hardware" / "link" / "noise" / "tables"
OUT_DIR = ROOT / "results" / "link-noise"
OUT_TABLES_SWEEP = OUT_DIR / "tables"


def set_node(cfg: dict, node: str, I: int, F: int) -> None:
    """Set signed node (W, F) from integer bits I (excluding sign) and fraction bits F."""
    W = I + F + 1
    assert W >= 2, f"Invalid width W={W} for {node} (I={I}, F={F})"
    cfg["nodes"][node] = [W, F]


def make_frac_table(base: dict, name: str, node: str, F: int, I_wide: int = 16) -> dict:
    c = copy.deepcopy(base)
    c["name"] = name
    # Keep I >= I_wide so saturation never triggers during fractional sweep
    set_node(c, node, I_wide, F)
    return c


def make_int_table(base: dict, name: str, node: str, I: int, F_wide: int = 16) -> dict:
    c = copy.deepcopy(base)
    c["name"] = name
    set_node(c, node, I, F_wide)
    return c


def main() -> None:
    base = json.loads(BASE_PATH.read_text())
    OUT_TABLES_PERM.mkdir(parents=True, exist_ok=True)
    OUT_TABLES_SWEEP.mkdir(parents=True, exist_ok=True)
    (OUT_DIR / "meas").mkdir(parents=True, exist_ok=True)

    jobs = []

    def add_job(job_id: str, group: str, scen: str, cfg: dict, n_frames_or_calls: int, perm: bool = False):
        tdir = OUT_TABLES_PERM if perm else OUT_TABLES_SWEEP
        tpath = tdir / f"{job_id}.json"
        tpath.write_text(json.dumps(cfg, indent=2) + "\n")
        pred = evaluate_noise_model(cfg)
        sc_pred = pred["scenarios"][scen]
        jobs.append({
            "id": job_id,
            "group": group,
            "scenario": scen,
            "table_path": str(tpath.relative_to(ROOT)),
            "size": n_frames_or_calls,
            "pred_total_db": sc_pred["total_loss_db"],
            "pred_lin_db": sc_pred["linear_loss_db"],
            "pred_nonlin_db": sc_pred["nonlin_loss_db"],
            "pred_sat_db": sc_pred["sat_loss_db"],
            "pred_feasible": pred["feasible"],
        })

    # 0. Baselines (wide_f1)
    add_job("ref_awgn_1200", "ref", "awgn_9600", copy.deepcopy(base), 1200)
    add_job("ref_qs27_90",   "ref", "qs_2_7",    copy.deepcopy(base), 90)
    add_job("ref_qs27_114",  "ref", "qs_2_7",    copy.deepcopy(base), 114)
    add_job("ref_qs275_114", "ref", "qs_2_7p5",  copy.deepcopy(base), 114)

    # 1. N2-a: Single-node fractional-bit sensitivity (AWGN 9600, 600 frames paired)
    awgn_frac_specs = [
        ("mf.input",        [0, 1, 2]),
        ("mf.product",      [3, 4, 5]),
        ("mf.acc",          [4]),
        ("mf.out",          [0, 1, 2]),
        ("finger.input",    [1]),
        ("finger.despread", [0, 1, 2]),
        ("rake.acc",        [0, 1, 2]),
        ("rake.shift",      [3, 4, 5]),
        ("rake.sym",        [3, 4, 5]),
        ("pilot.shift",     [0]),
        ("pilot.sym",       [1, 2, 3]),
        ("pilot.maAcc",     [4]),
        ("pilot.hHat",      [4, 5, 6]),
        ("rake.weighted",   [7, 8, 9]),
        ("rake.mrc",        [7, 8]),
        ("rake.soft",       [6, 7, 8]),
    ]
    for nd, fs in awgn_frac_specs:
        tag = nd.replace(".", "_")
        for F in fs:
            jid = f"frac_awgn_{tag}_F{F}"
            add_job(jid, "n2a_frac_awgn", "awgn_9600", make_frac_table(base, jid, nd, F), 600)

    # 2. N2-b: Single-node fractional-bit sensitivity (QS [2,7], 90 stratified calls)
    qs_frac_specs = [
        ("mf.input",        [1]),
        ("mf.product",      [4]),
        ("mf.out",          [1]),
        ("finger.despread", [0, 1]),
        ("rake.acc",        [0, 1]),
        ("rake.shift",      [3, 4]),
        ("rake.sym",        [4, 5]),
        ("pilot.sym",       [1, 2]),
        ("pilot.hHat",      [4, 5, 6]),
        ("rake.weighted",   [7, 8, 9]),
        ("rake.mrc",        [7, 8]),
        ("rake.soft",       [7, 8]),
    ]
    for nd, fs in qs_frac_specs:
        tag = nd.replace(".", "_")
        for F in fs:
            jid = f"frac_qs27_{tag}_F{F}"
            add_job(jid, "n2b_frac_qs27", "qs_2_7", make_frac_table(base, jid, nd, F), 90)

    # 3. N2-c: Non-white / non-linear variables (AWGN 1200 frames + select QS 90 calls)
    # 3a. ADC x AGC targetPower
    adc_specs = [
        (3, 1, 0.5), (3, 1, 1.0), (3, 1, 2.0),
        (4, 2, 0.5), (4, 2, 1.0), (4, 2, 2.0),
        (5, 3, 1.0), (4, 1, 1.0),
    ]
    for W, F, ptgt in adc_specs:
        c = copy.deepcopy(base)
        pt_s = str(ptgt).replace(".", "p")
        jid = f"nonlin_adc_W{W}_F{F}_P{pt_s}"
        c["name"] = jid
        c["nodes"]["adc.out"] = [W, F]
        c["agc"]["targetPower"] = ptgt
        add_job(jid, "n2c_adc", "awgn_9600", c, 600)

    # 3b. mf.coef
    for F in [3, 4, 5, 6]:
        c = copy.deepcopy(base)
        jid = f"nonlin_mfcoef_F{F}"
        c["name"] = jid
        c["nodes"]["mf.coef"] = [F + 1, F]  # |h| < 0.42 -> I=0
        add_job(jid, "n2c_mfcoef", "awgn_9600", c, 600)

    # 3c. Viterbi q / shift / metricWidth
    vit_specs = [
        (3, 5, 4, 14), (3, 6, 4, 14), (3, 7, 4, 14),
        (4, 6, 5, 14), (4, 7, 5, 14), (4, 8, 5, 14),
        (5, 7, 6, 14), (5, 8, 6, 14),
        (4, 7, 5, 6),  (4, 7, 5, 7),  (4, 7, 5, 8), (4, 7, 5, 9),
    ]
    for q, sh, bw, mw in vit_specs:
        c = copy.deepcopy(base)
        jid = f"nonlin_vit_q{q}_sh{sh}_mw{mw}"
        c["name"] = jid
        c["vit"]["q"] = q
        c["vit"]["shift"] = sh
        c["vit"]["branchWidth"] = bw
        c["vit"]["metricWidth"] = mw
        add_job(jid, "n2c_vit", "awgn_9600", c, 600)

    # 3d. Decision blocks: AGC & Searcher (keep accumulator F >= input F so fx_acc fast path stays active)
    c_agc1 = copy.deepcopy(base)
    c_agc1["name"] = "dec_agc_tight"
    set_node(c_agc1, "agc.detector", 3, 3)
    set_node(c_agc1, "agc.sq", 6, 2)
    set_node(c_agc1, "agc.acc", 13, 2)
    set_node(c_agc1, "agc.threshLo", 13, 2)
    set_node(c_agc1, "agc.threshHi", 13, 2)
    add_job("dec_agc_tight_awgn", "n2c_dec", "awgn_9600", c_agc1, 600)

    c_agc2 = copy.deepcopy(base)
    c_agc2["name"] = "dec_agc_vtight"
    set_node(c_agc2, "agc.detector", 2, 2)
    set_node(c_agc2, "agc.sq", 5, 1)
    set_node(c_agc2, "agc.acc", 12, 1)
    set_node(c_agc2, "agc.threshLo", 12, 1)
    set_node(c_agc2, "agc.threshHi", 12, 1)
    add_job("dec_agc_vtight_awgn", "n2c_dec", "awgn_9600", c_agc2, 600)

    c_srch1 = copy.deepcopy(base)
    c_srch1["name"] = "dec_srch_tight"
    set_node(c_srch1, "search.input", 3, 2)
    set_node(c_srch1, "search.despread", 4, 2)
    set_node(c_srch1, "search.cohAcc", 11, 2)
    set_node(c_srch1, "search.cohScaled", 2, 3)
    set_node(c_srch1, "search.sq", 3, 4)
    for k in ("search.instEnergy", "search.iirDiff", "search.iirStep", "search.avgEnergy"):
        set_node(c_srch1, k, 7, 4)
    set_node(c_srch1, "search.floorSum", 5, 4)
    add_job("dec_srch_tight_awgn", "n2c_dec", "awgn_9600", c_srch1, 600)
    add_job("dec_srch_tight_qs27", "n2c_dec", "qs_2_7",    c_srch1, 90)

    c_srch2 = copy.deepcopy(base)
    c_srch2["name"] = "dec_srch_vtight"
    set_node(c_srch2, "search.input", 2, 1)
    set_node(c_srch2, "search.despread", 3, 1)
    set_node(c_srch2, "search.cohAcc", 10, 1)
    set_node(c_srch2, "search.cohScaled", 1, 2)
    set_node(c_srch2, "search.sq", 2, 2)
    for k in ("search.instEnergy", "search.iirDiff", "search.iirStep", "search.avgEnergy"):
        set_node(c_srch2, k, 6, 2)
    set_node(c_srch2, "search.floorSum", 4, 2)
    add_job("dec_srch_vtight_awgn", "n2c_dec", "awgn_9600", c_srch2, 600)
    add_job("dec_srch_vtight_qs27", "n2c_dec", "qs_2_7",    c_srch2, 90)

    # 4. N2-d: Integer-bit saturation calibration
    int_awgn_specs = [
        ("mf.out",          [0, 1, 2]),
        ("finger.despread", [1, 2]),
        ("rake.acc",        [4, 5]),
        ("rake.sym",        [-2, -1, 0]),
        ("pilot.hHat",      [-4, -3]),
        ("rake.soft",       [-5, -4]),
    ]
    for nd, is_ in int_awgn_specs:
        tag = nd.replace(".", "_")
        for I in is_:
            i_s = f"m{-I}" if I < 0 else str(I)
            jid = f"int_awgn_{tag}_I{i_s}"
            add_job(jid, "n2d_int_awgn", "awgn_9600", make_int_table(base, jid, nd, I), 600)

    int_qs_specs = [
        ("mf.out",      [1, 2]),
        ("pilot.maAcc", [4, 5]),
        ("pilot.hHat",  [-2, -1]),
        ("rake.sym",    [-1, 0]),
        ("rake.soft",   [-2, -1]),
    ]
    for nd, is_ in int_qs_specs:
        tag = nd.replace(".", "_")
        for I in is_:
            i_s = f"m{-I}" if I < 0 else str(I)
            jid = f"int_qs27_{tag}_I{i_s}"
            add_job(jid, "n2d_int_qs27", "qs_2_7", make_int_table(base, jid, nd, I), 114)

    # 5. N2-e: 10 random multi-node additivity tables (pred loss 0.1 - 0.5 dB) on ALL 3 scenarios
    rng = random.Random(20261120)
    add_tables = []
    attempts = 0
    while len(add_tables) < 10 and attempts < 5000:
        attempts += 1
        c = copy.deepcopy(base)
        idx = len(add_tables) + 1
        c["name"] = f"add_{idx:02d}"
        # Sample realistic compact widths across the whole receiver
        ptgt = rng.choice([0.5, 1.0, 1.0, 1.5])
        c["agc"]["targetPower"] = ptgt
        w_adc = rng.choice([4, 5, 6, 7])
        f_adc = w_adc - 2 if ptgt <= 1.0 else w_adc - 3
        c["nodes"]["adc.out"] = [w_adc, f_adc]
        set_node(c, "mf.input",   rng.choice([3, 4]), rng.choice([2, 3, 4]))
        f_mc = rng.choice([5, 6, 7, 8])
        c["nodes"]["mf.coef"] = [f_mc + 1, f_mc]
        f_mp = rng.choice([5, 6, 7, 8])
        set_node(c, "mf.product", 2, f_mp)
        set_node(c, "mf.acc",     4, rng.choice([f_mp, f_mp + 1]))
        set_node(c, "mf.out",     rng.choice([3, 4]), rng.choice([2, 3, 4]))
        set_node(c, "finger.input",    4, rng.choice([2, 3, 4]))
        set_node(c, "finger.despread", 4, rng.choice([1, 2, 3]))
        set_node(c, "rake.acc",        7, rng.choice([1, 2, 3]))
        set_node(c, "rake.shift",      2, rng.choice([4, 5, 6]))
        set_node(c, "rake.sym",        1, rng.choice([5, 6, 7]))
        set_node(c, "pilot.acc",       8, rng.choice([1, 2]))
        set_node(c, "pilot.shift",     2, rng.choice([2, 3, 4]))
        f_psym = rng.choice([3, 4, 5])
        set_node(c, "pilot.sym",       1, f_psym)
        set_node(c, "pilot.maAcc",     7, f_psym)  # F_ma >= F_pil_sym
        set_node(c, "pilot.hHat",      0, rng.choice([5, 6, 7, 8]))
        set_node(c, "rake.weighted",   0, rng.choice([8, 9, 10]))
        set_node(c, "rake.mrc",        1, rng.choice([8, 9, 10]))
        set_node(c, "rake.soft",       1, rng.choice([8, 9, 10]))
        # Tight decision nodes (within safe bounds; keep acc F == input F for fast fx_acc)
        set_node(c, "agc.detector", 3, 3)
        set_node(c, "agc.sq", 6, 2)
        set_node(c, "agc.acc", 13, 2)
        set_node(c, "agc.threshLo", 13, 2)
        set_node(c, "agc.threshHi", 13, 2)
        set_node(c, "search.input", 3, 2)
        set_node(c, "search.despread", 4, 2)
        set_node(c, "search.cohAcc", 11, 2)
        set_node(c, "search.cohScaled", 2, 3)
        set_node(c, "search.sq", 3, 4)
        for k in ("search.instEnergy", "search.iirDiff", "search.iirStep", "search.avgEnergy"):
            set_node(c, k, 7, 4)
        set_node(c, "search.floorSum", 5, 4)
        # Viterbi
        q_v = rng.choice([4, 5, 6, 8])
        sh_v = rng.choice([6, 7, 8]) if q_v <= 5 else rng.choice([8, 9, 10])
        c["vit"]["q"] = q_v
        c["vit"]["shift"] = sh_v
        c["vit"]["branchWidth"] = q_v + 1
        c["vit"]["metricWidth"] = q_v + 5
        c["vit"]["depth"] = rng.choice([48, 64, 96, 192])

        pred = evaluate_noise_model(c)
        if not pred["feasible"]:
            continue
        la = pred["scenarios"]["awgn_9600"]["total_loss_db"]
        lq = pred["scenarios"]["qs_2_7"]["total_loss_db"]
        # Spread across 0.10 - 0.50 dB in BOTH AWGN and QS
        if 0.08 <= la <= 0.52 and 0.10 <= lq <= 0.52:
            # Ensure diversity of total loss across the 10 tables
            add_tables.append((c, la, lq))

    assert len(add_tables) == 10, f"Only found {len(add_tables)} additivity tables"
    for idx, (c, la, lq) in enumerate(add_tables, 1):
        tname = f"add_{idx:02d}"
        # Save permanent table once
        tpath = OUT_TABLES_PERM / f"{tname}.json"
        tpath.write_text(json.dumps(c, indent=2) + "\n")
        pred = evaluate_noise_model(c)
        for scen, sz in [("awgn_9600", 1200), ("qs_2_7", 114), ("qs_2_7p5", 114)]:
            sc_pred = pred["scenarios"][scen]
            jobs.append({
                "id": f"{tname}_{scen}",
                "group": "n2e_additivity",
                "scenario": scen,
                "table_path": str(tpath.relative_to(ROOT)),
                "size": sz,
                "pred_total_db": sc_pred["total_loss_db"],
                "pred_lin_db": sc_pred["linear_loss_db"],
                "pred_nonlin_db": sc_pred["nonlin_loss_db"],
                "pred_sat_db": sc_pred["sat_loss_db"],
                "pred_feasible": pred["feasible"],
            })

    manifest_path = OUT_DIR / "n2_manifest.json"
    manifest_path.write_text(json.dumps({"jobs": jobs}, indent=2) + "\n")
    print(f"Generated {len(jobs)} N2 jobs in {manifest_path}")
    by_grp = {}
    for j in jobs:
        by_grp[j["group"]] = by_grp.get(j["group"], 0) + 1
    for g, cnt in by_grp.items():
        print(f"  {g:18s}: {cnt} jobs")
    print("\nAdditivity tables (pred AWGN / QS27 / QS275 dB):")
    for idx, (c, _, _) in enumerate(add_tables, 1):
        p = evaluate_noise_model(c)["scenarios"]
        print(f"  add_{idx:02d}: {p['awgn_9600']['total_loss_db']:.3f} / {p['qs_2_7']['total_loss_db']:.3f} / {p['qs_2_7p5']['total_loss_db']:.3f} dB  (adc={c['nodes']['adc.out']}, P={c['agc']['targetPower']}, vit q={c['vit']['q']} sh={c['vit']['shift']} d={c['vit']['depth']})")


if __name__ == "__main__":
    main()
