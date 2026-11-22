#!/usr/bin/env python3
"""Per-module sky130 width sweeps, OLS area-model fitting, and hold-out validation (H2).

Sweeps each RTL module in hardware/link/rtl/ across a rich set of width tables using
Yosys + sky130, fits a physically grounded linear-in-features area model per module,
evaluates fit residuals, and validates full-receiver prediction error (< 5% required)
on 25 independent hold-out random width tables.
"""
import argparse
from concurrent.futures import ThreadPoolExecutor, as_completed
import copy
import json
import math
from pathlib import Path
import random
import sys

import numpy as np

COST_DIR = Path(__file__).resolve().parent
ROOT = COST_DIR.parents[2]
WIDTHS_DIR = ROOT / "hardware/link/widths"
WIDE_JSON = WIDTHS_DIR / "wide_f1.json"
HOLDOUT_DIR = WIDTHS_DIR / "holdout"
RESULTS_DIR = ROOT / "results/link-rtl/cost"

sys.path.insert(0, str(COST_DIR))
from synth_module import synth_module  # noqa: E402

MODULES = [
    "rx_pn_gen",
    "rx_agc",
    "rx_mf",
    "rx_delay_buf",
    "rx_searcher",
    "rx_fingers",
    "rx_pilot_ma",
    "rx_mrc_deint",
    "rx_viterbi",
]


def _w(cfg: dict, node: str) -> float:
    return float(cfg["nodes"][node][0])


def _f(cfg: dict, node: str) -> float:
    return float(cfg["nodes"][node][1])


def _i(cfg: dict, node: str) -> float:
    return float(cfg["nodes"][node][0] - cfg["nodes"][node][1] - 1)


def _w_eff_chain(cfg: dict, src: str, dst: str) -> float:
    """Effective non-constant bit width of dst after fx_quant_s from src (Yosys wreduce)."""
    return 1.0 + min(_i(cfg, src), _i(cfg, dst)) + min(_f(cfg, src), _f(cfg, dst))


def extract_features(module: str, cfg: dict) -> tuple[list[str], list[float]]:
    """Physically grounded feature vector per module (constant, adders/regs, mul bit-products)."""
    vit = cfg["vit"]
    if module == "rx_pn_gen":
        return ["const"], [1.0]
    if module == "rx_agc":
        w_adc = _w(cfg, "adc.out")
        w_det = _w(cfg, "agc.detector")
        w_det_eff = _w_eff_chain(cfg, "adc.out", "agc.detector")
        w_sq = _w(cfg, "agc.sq")
        w_acc = _w(cfg, "agc.acc")
        df_sq_acc = abs(_f(cfg, "agc.sq") - _f(cfg, "agc.acc"))
        return (
            ["const", "W_adc", "W_det", "W_det_eff", "W_det_eff^2", "W_sq", "W_acc", "|F_sq-F_acc|"],
            [1.0, w_adc, w_det, w_det_eff, w_det_eff * w_det_eff, w_sq, w_acc, df_sq_acc],
        )
    if module == "rx_mf":
        w_adc = _w(cfg, "adc.out")
        w_in = _w(cfg, "mf.input")
        w_in_eff = _w_eff_chain(cfg, "adc.out", "mf.input")
        w_coef_eff = 1.0 + _f(cfg, "mf.coef")  # |h_k| < 0.5 -> integer bits are sign-extension
        w_prod = _w(cfg, "mf.product")
        w_acc = _w(cfg, "mf.acc")
        w_out = _w(cfg, "mf.out")
        df_pa = abs(_f(cfg, "mf.product") - _f(cfg, "mf.acc"))
        return (
            ["const", "W_adc", "W_in", "W_in_eff", "W_coef_eff", "W_in_eff*W_coef_eff", "W_prod", "W_acc", "W_out", "|F_prod-F_acc|"],
            [1.0, w_adc, w_in, w_in_eff, w_coef_eff, w_in_eff * w_coef_eff, w_prod, w_acc, w_out, df_pa],
        )
    if module == "rx_delay_buf":
        w_mf = _w(cfg, "mf.out")
        return ["const", "W_mf_out"], [1.0, w_mf]
    if module == "rx_searcher":
        w_mf = _w(cfg, "mf.out")
        w_in_eff = _w_eff_chain(cfg, "mf.out", "search.input")
        w_des = _w(cfg, "search.despread")
        w_coh = _w(cfg, "search.cohAcc")
        w_scl = _w(cfg, "search.cohScaled")
        w_sq = _w(cfg, "search.sq")
        w_inst = _w(cfg, "search.instEnergy")
        w_diff = _w(cfg, "search.iirDiff")
        w_step = _w(cfg, "search.iirStep")
        w_avg = _w(cfg, "search.avgEnergy")
        w_flr = _w(cfg, "search.floorSum")
        return (
            [
                "const", "W_mf", "W_in_eff", "W_des", "W_coh", "W_scl", "W_scl^2",
                "W_sq", "W_inst", "W_diff", "W_step", "W_avg", "W_flr",
            ],
            [
                1.0, w_mf, w_in_eff, w_des, w_coh, w_scl, w_scl * w_scl,
                w_sq, w_inst, w_diff, w_step, w_avg, w_flr,
            ],
        )
    if module == "rx_fingers":
        w_mf = _w(cfg, "mf.out")
        w_in_eff = _w_eff_chain(cfg, "mf.out", "finger.input")
        w_des = _w(cfg, "finger.despread")
        w_pacc = _w(cfg, "pilot.acc")
        w_psh = _w(cfg, "pilot.shift")
        w_pc_eff = 1.0 + _f(cfg, "pilot.scaleCoef")
        w_psym = _w(cfg, "pilot.sym")
        w_racc = _w(cfg, "rake.acc")
        w_rsh = _w(cfg, "rake.shift")
        w_rc_eff = 2.0 + _f(cfg, "rake.scaleCoef")
        w_rsym = _w(cfg, "rake.sym")
        mul_prod = max(w_psh, w_rsh) * max(w_pc_eff, w_rc_eff)
        return (
            [
                "const", "W_mf", "W_in_eff", "W_des",
                "W_pacc", "W_psh", "W_pc_eff", "W_psym",
                "W_racc", "W_rsh", "W_rc_eff", "W_rsym",
                "mul_eff",
            ],
            [
                1.0, w_mf, w_in_eff, w_des,
                w_pacc, w_psh, w_pc_eff, w_psym,
                w_racc, w_rsh, w_rc_eff, w_rsym,
                mul_prod,
            ],
        )
    if module == "rx_pilot_ma":
        w_psym = _w(cfg, "pilot.sym")
        w_pma = _w(cfg, "pilot.maAcc")
        w_hhat = _w(cfg, "pilot.hHat")
        w_rsym = _w(cfg, "rake.sym")
        df_ma = abs(_f(cfg, "pilot.sym") - _f(cfg, "pilot.maAcc"))
        return (
            ["const", "W_psym", "W_pma", "W_hhat", "W_rsym", "|F_sym-F_ma|"],
            [1.0, w_psym, w_pma, w_hhat, w_rsym, df_ma],
        )
    if module == "rx_mrc_deint":
        w_hhat = _w(cfg, "pilot.hHat")
        w_rsym = _w(cfg, "rake.sym")
        w_wgt = _w(cfg, "rake.weighted")
        w_mrc = _w(cfg, "rake.mrc")
        w_rep = _w(cfg, "rake.repAcc")
        w_soft = _w(cfg, "rake.soft")
        q = float(vit["q"])
        return (
            ["const", "W_hhat", "W_rsym", "W_hhat*W_rsym", "W_wgt", "W_mrc", "W_rep", "W_soft", "VIT_Q"],
            [1.0, w_hhat, w_rsym, w_hhat * w_rsym, w_wgt, w_mrc, w_rep, w_soft, q],
        )
    if module == "rx_viterbi":
        q = float(vit["q"])
        bw = float(vit["branchWidth"])
        mw = float(vit["metricWidth"])
        depth = float(vit.get("depth") or 192)
        return (
            ["const", "VIT_Q", "VIT_BW", "VIT_MW", "VIT_TB_DEPTH"],
            [1.0, q, bw, mw, depth],
        )
    raise ValueError(f"Unknown module {module}")


def make_sweep_configs(module: str, base_wide: dict, rand_tables: list[dict]) -> list[dict]:
    """Build training width tables for one module: wide + 25 random + targeted boundary points."""
    if module == "rx_pn_gen":
        return [base_wide]
    cfgs = [base_wide] + rand_tables
    # Add 4 targeted corner points (all-min, all-mid, large-mul, small-mul) for strong conditioning
    rng = random.Random(1000 + MODULES.index(module))
    for tag, scale in [("corner_lo", 0.35), ("corner_mid", 0.65), ("corner_hi", 0.90)]:
        c = copy.deepcopy(base_wide)
        c["name"] = f"{module}_{tag}"
        for k, (w, f) in c["nodes"].items():
            nw = max(6, int(round(w * scale)))
            nf = max(2, min(nw - 2, int(round(f * scale))))
            c["nodes"][k] = [nw, nf]
        c["nodes"]["agc.threshLo"] = list(c["nodes"]["agc.acc"])
        c["nodes"]["agc.threshHi"] = list(c["nodes"]["agc.acc"])
        q = max(3, min(13, int(round(13 * scale))))
        c["vit"]["q"] = q
        c["vit"]["branchWidth"] = q + 1
        c["vit"]["metricWidth"] = max(q + 5, int(round(20 * scale)))
        c["vit"]["shift"] = max(2, q - 1)
        c["vit"]["depth"] = rng.choice([24, 48, 96, 192])
        cfgs.append(c)
    return cfgs


def fit_module_ols(module: str, samples: list[dict]) -> dict:
    """Fit relative-error-weighted OLS (w_i = 1/y_i) so narrow and wide points are balanced."""
    feat_names = None
    X_rows = []
    y_vals = []
    for s in samples:
        names, vec = extract_features(module, s["cfg"])
        feat_names = names
        X_rows.append(vec)
        y_vals.append(s["logic_area"])

    X = np.asarray(X_rows, dtype=float)
    y = np.asarray(y_vals, dtype=float)
    w = 1.0 / np.maximum(y, 1.0)
    Xw = X * w[:, None]
    yw = y * w
    coeffs, _, _, _ = np.linalg.lstsq(Xw, yw, rcond=None)
    y_hat = X @ coeffs
    rel_err = np.abs(y_hat - y) / np.maximum(y, 1e-9)
    ss_res = float(np.sum((y - y_hat) ** 2))
    ss_tot = float(np.sum((y - np.mean(y)) ** 2))
    r2 = 1.0 - ss_res / ss_tot if ss_tot > 1e-9 else 1.0

    return {
        "module": module,
        "feature_names": feat_names,
        "coeffs": [round(float(c), 6) for c in coeffs],
        "n_samples": len(samples),
        "r2": round(r2, 6),
        "max_rel_err_pct": round(float(np.max(rel_err) * 100.0), 3),
        "mean_rel_err_pct": round(float(np.mean(rel_err) * 100.0), 3),
    }


def predict_module(model_entry: dict, cfg: dict) -> float:
    _, vec = extract_features(model_entry["module"], cfg)
    return float(sum(c * v for c, v in zip(model_entry["coeffs"], vec)))


def run_baseline(jobs: int) -> dict:
    wide = json.loads(WIDE_JSON.read_text())
    out = {}
    with ThreadPoolExecutor(max_workers=jobs) as pool:
        futs = {pool.submit(synth_module, m, wide): m for m in MODULES}
        for fut in as_completed(futs):
            m = futs[fut]
            res = fut.result()
            out[m] = res
            print(
                f"WIDE {m:<14s}: logic={res['logic_area']:10.2f} um^2 | "
                f"mem_bits={res['resources']['inferred_mem_bits']:6d} | "
                f"muls={res['resources']['mul_count']} | regs={res['resources']['reg_bits']}",
                flush=True,
            )
    return out


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--jobs", type=int, default=10)
    parser.add_argument("--baseline-only", action="store_true")
    args = parser.parse_args()

    RESULTS_DIR.mkdir(parents=True, exist_ok=True)
    wide = json.loads(WIDE_JSON.read_text())
    baseline = run_baseline(args.jobs)
    (RESULTS_DIR / "wide_baseline.json").write_text(json.dumps(baseline, indent=2) + "\n")
    if args.baseline_only:
        return

    # Load 25 random training tables and 25 hold-out tables
    rand_tables = [
        json.loads(p.read_text())
        for p in sorted((WIDTHS_DIR / "random").glob("rand_*.json"))
    ]
    holdout_tables = [
        json.loads(p.read_text())
        for p in sorted(HOLDOUT_DIR.glob("holdout_*.json"))
    ]

    # 1. Per-module width sweeps (training set)
    sweep_tasks = []
    for m in MODULES:
        for cfg in make_sweep_configs(m, wide, rand_tables):
            sweep_tasks.append((m, cfg))

    print(f"\nRunning {len(sweep_tasks)} per-module training synthesis jobs (jobs={args.jobs})...", flush=True)
    train_data = {m: [] for m in MODULES}
    with ThreadPoolExecutor(max_workers=args.jobs) as pool:
        futs = {pool.submit(synth_module, m, cfg): (m, cfg) for m, cfg in sweep_tasks}
        done = 0
        for fut in as_completed(futs):
            m, cfg = futs[fut]
            res = fut.result()
            train_data[m].append({
                "width_name": cfg["name"],
                "cfg": cfg,
                "logic_area": res["logic_area"],
                "inferred_mem_bits": res["resources"]["inferred_mem_bits"],
                "memories": res["memories"],
            })
            done += 1
            if done % 25 == 0 or done == len(sweep_tasks):
                print(f"  Training progress: {done}/{len(sweep_tasks)}", flush=True)

    # Fit per-module models
    (RESULTS_DIR / "train_data.json").write_text(json.dumps(train_data, indent=2) + "\n")
    models = {}
    print("\n=== Per-Module OLS Fit Summary ===", flush=True)
    for m in MODULES:
        fit = fit_module_ols(m, train_data[m])
        models[m] = fit
        print(
            f"  {m:<14s}: n={fit['n_samples']:2d}, R2={fit['r2']:.5f}, "
            f"mean_err={fit['mean_rel_err_pct']:5.2f}%, max_err={fit['max_rel_err_pct']:5.2f}%",
            flush=True,
        )

    # 2. Full-receiver hold-out validation on 25 independent random width tables
    holdout_tasks = []
    for cfg in holdout_tables:
        for m in MODULES:
            holdout_tasks.append((m, cfg))

    print(f"\nRunning {len(holdout_tasks)} hold-out synthesis jobs (25 tables x 9 modules)...", flush=True)
    holdout_meas = {cfg["name"]: {} for cfg in holdout_tables}
    with ThreadPoolExecutor(max_workers=args.jobs) as pool:
        futs = {pool.submit(synth_module, m, cfg): (m, cfg) for m, cfg in holdout_tasks}
        done = 0
        for fut in as_completed(futs):
            m, cfg = futs[fut]
            res = fut.result()
            holdout_meas[cfg["name"]][m] = res
            done += 1
            if done % 25 == 0 or done == len(holdout_tasks):
                print(f"  Hold-out progress: {done}/{len(holdout_tasks)}", flush=True)

    # Load storage calibration
    stor_cal = json.loads((COST_DIR / "storage_calibration.json").read_text())
    um2_per_bit = float(stor_cal["slope_um2_per_bit"])

    print("\n=== Hold-Out Full-Receiver Validation (25 tables) ===", flush=True)
    holdout_report = []
    for cfg in holdout_tables:
        name = cfg["name"]
        meas_logic = sum(holdout_meas[name][m]["logic_area"] for m in MODULES)
        pred_logic = sum(predict_module(models[m], cfg) for m in MODULES)
        meas_bits = sum(holdout_meas[name][m]["resources"]["inferred_mem_bits"] for m in MODULES)
        rel_err = abs(pred_logic - meas_logic) / meas_logic * 100.0
        holdout_report.append({
            "name": name,
            "meas_logic_area": round(meas_logic, 2),
            "pred_logic_area": round(pred_logic, 2),
            "logic_rel_err_pct": round(rel_err, 3),
            "meas_inferred_mem_bits": meas_bits,
            "per_module_meas": {m: round(holdout_meas[name][m]["logic_area"], 2) for m in MODULES},
            "per_module_pred": {m: round(predict_module(models[m], cfg), 2) for m in MODULES},
        })
        print(
            f"  {name}: meas={meas_logic:10.2f}, pred={pred_logic:10.2f}, "
            f"err={rel_err:5.2f}%, mem_bits={meas_bits}",
            flush=True,
        )

    errs = [r["logic_rel_err_pct"] for r in holdout_report]
    print(f"\nHold-out logic error: mean={sum(errs)/len(errs):.3f}%, max={max(errs):.3f}%", flush=True)

    # Save complete model JSON
    area_model = {
        "liberty": str(COST_DIR / "storage_calibration.json"),
        "storage_um2_per_bit": um2_per_bit,
        "modules": models,
        "wide_baseline": {
            m: {
                "logic_area": round(baseline[m]["logic_area"], 2),
                "inferred_mem_bits": baseline[m]["resources"]["inferred_mem_bits"],
                "memories": baseline[m]["memories"],
            }
            for m in MODULES
        },
        "holdout_summary": {
            "count": len(holdout_report),
            "mean_logic_err_pct": round(sum(errs) / len(errs), 3),
            "max_logic_err_pct": round(max(errs), 3),
        },
    }
    (COST_DIR / "area_model.json").write_text(json.dumps(area_model, indent=2) + "\n")
    (RESULTS_DIR / "holdout_report.json").write_text(json.dumps(holdout_report, indent=2) + "\n")
    print(f"Saved {COST_DIR / 'area_model.json'} and {RESULTS_DIR / 'holdout_report.json'}")


if __name__ == "__main__":
    main()
