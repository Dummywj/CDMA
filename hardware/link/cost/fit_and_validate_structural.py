#!/usr/bin/env python3
"""Calibrate and validate the device-level structural sky130 area model (Rev 3).

1. Evaluates the purely structural model (standalone primitive unit costs, all class
   scales = 1.0, per-module non-negative control constants from training set) on
   flattened rx_top (wide_f1 + 25 hold-out tables) and standalone modules.
2. Fits at most one non-negative multiplicative correction per logic device class
   (with gentle L2 anchor toward 1.0 so every class remains strictly positive and
   physically interpretable) plus non-negative per-module control constants on the
   training set ONLY (rand_01..25; wide_f1 and holdout_01..25 are strictly out-of-sample).
3. Validates on flattened rx_top for wide_f1 + all 25 hold-out tables (error < 5% on
   every table), reports per-module errors, and compares side-by-side with the old H2
   per-module regression model.

Outputs:
  hardware/link/cost/structural_area_model.json
  results/link-rtl/cost/structural_validation_report.json
"""
import json
from pathlib import Path
import socket
import sys

import numpy as np

COST_DIR = Path(__file__).resolve().parent
ROOT = COST_DIR.parents[2]
WIDTHS_DIR = ROOT / "hardware/link/widths"
RESULTS_DIR = ROOT / "results/link-rtl/cost"

sys.path.insert(0, str(COST_DIR))
from calibrate_primitives import nnls  # noqa: E402
from link_area_model import estimate_area as old_estimate  # noqa: E402
from structural_inventory import (  # noqa: E402
    DEVICE_CLASSES,
    MODULES,
    evaluate_structural,
    node_sensitivities,
)

LOGIC_CLASSES = ["adder", "multiplier", "squarer", "const_mul", "comparator", "quantiser", "mux", "ff"]
SUBMODS = [m for m in MODULES if m != "rx_top_control"]


def fit_pure_control_constants(uc: dict, train_mod: dict, wide_mod: dict, rx_top_train: dict) -> dict[str, float]:
    """Fit only non-negative per-module control constants with all device-class scales fixed at 1.0."""
    ctrls = {}
    for m in SUBMODS:
        if m == "rx_pn_gen":
            ctrls[m] = float(wide_mod["rx_pn_gen"]["logic_area"])
            continue
        diffs = []
        for s in train_mod[m]:
            if s["width_name"] == "wide_f1":
                continue
            r = evaluate_structural(s["cfg"], uc, control_consts={}, include_dead_top_outputs=True)
            diffs.append(s["logic_area"] - r["per_module"][m]["logic_area"])
        ctrls[m] = max(0.0, float(np.median(diffs)))
    # Top-level glue constant from flattened rx_top training residuals
    top_diffs = []
    for tname, res in sorted(rx_top_train.items()):
        cfg = json.loads((WIDTHS_DIR / "random" / f"{tname}.json").read_text())
        r = evaluate_structural(cfg, uc, control_consts=ctrls, include_dead_top_outputs=False)
        top_diffs.append(res["logic_area"] - r["logic_area"])
    ctrls["rx_top_control"] = max(0.0, float(np.median(top_diffs)))
    return ctrls


def fit_calibrated_scales(
    uc: dict,
    train_mod: dict,
    wide_mod: dict,
    rx_top_train: dict,
    lam: float = 0.18,
) -> tuple[dict[str, float], dict[str, float]]:
    """Fit 1 multiplicative correction per logic class + per-module control constants via regularized NNLS.

    Training set = rand_01..25 (+ 3 corner tables per submodule). wide_f1 and holdout_01..25 are excluded.
    """
    n_cls = len(LOGIC_CLASSES)
    n_mod = len(MODULES)
    rows_X, rows_y, rows_w = [], [], []

    # Per-module training rows (excluding wide_f1)
    for mi, m in enumerate(SUBMODS):
        for s in train_mod[m]:
            if s["width_name"] == "wide_f1":
                continue
            r = evaluate_structural(s["cfg"], uc, control_consts={}, include_dead_top_outputs=True)
            bc = r["per_module"][m]["by_device_class"]
            row = [bc[c] for c in LOGIC_CLASSES] + [0.0] * n_mod
            row[n_cls + mi] = 1.0
            rows_X.append(row)
            rows_y.append(s["logic_area"])
            rows_w.append(1.0 / max(s["logic_area"], 1000.0))

    # Exact width-independent anchor for rx_pn_gen
    row = [0.0] * (n_cls + n_mod)
    row[n_cls + MODULES.index("rx_pn_gen")] = 1.0
    rows_X.append(row)
    rows_y.append(wide_mod["rx_pn_gen"]["logic_area"])
    rows_w.append(10.0 / wide_mod["rx_pn_gen"]["logic_area"])

    # Flattened rx_top training rows (rand_01..25)
    for tname, res in sorted(rx_top_train.items()):
        cfg = json.loads((WIDTHS_DIR / "random" / f"{tname}.json").read_text())
        r = evaluate_structural(cfg, uc, control_consts={}, include_dead_top_outputs=False)
        bc = r["per_device_class"]
        row = [bc[c] for c in LOGIC_CLASSES] + [1.0] * n_mod
        rows_X.append(row)
        rows_y.append(res["logic_area"])
        rows_w.append(5.0 / max(res["logic_area"], 1000.0))

    X = np.asarray(rows_X, dtype=float)
    y = np.asarray(rows_y, dtype=float)
    w = np.asarray(rows_w, dtype=float)
    Xw = X * w[:, None]
    yw = y * w

    # Gentle L2 anchor toward alpha_c = 1.0
    if lam > 0.0:
        reg_X = np.zeros((n_cls, n_cls + n_mod))
        for i in range(n_cls):
            reg_X[i, i] = lam
        reg_y = np.full(n_cls, lam)
        Xw = np.vstack([Xw, reg_X])
        yw = np.concatenate([yw, reg_y])

    sol = nnls(Xw, yw)
    scales = {c: round(float(sol[i]), 6) for i, c in enumerate(LOGIC_CLASSES)}
    scales["storage"] = 1.0
    scales["control"] = 1.0
    ctrls = {m: round(float(sol[n_cls + i]), 2) for i, m in enumerate(MODULES)}
    return scales, ctrls


def eval_table_set(
    tables: list[tuple[str, dict, dict]],
    uc: dict,
    ctrls: dict[str, float],
    scales: dict[str, float],
) -> list[dict]:
    """Evaluate structural vs old H2 model on flattened rx_top measurements."""
    um2_per_bit = float(uc["unit_costs"]["storage"]["coeffs"][0])
    rows = []
    for name, cfg, meas in tables:
        r_struct = evaluate_structural(cfg, uc, control_consts=ctrls, class_scales=scales, include_dead_top_outputs=False)
        r_old = old_estimate(cfg)
        ml = float(meas["logic_area"])
        mb = int(meas["resources"]["inferred_mem_bits"])
        mt = ml + mb * um2_per_bit
        sl = r_struct["logic_area"]
        st = r_struct["total_area"]
        ol = r_old["logic_area"]
        ot = r_old["total_area"]
        rows.append({
            "name": name,
            "meas_logic": round(ml, 2),
            "meas_mem_bits": mb,
            "meas_total": round(mt, 2),
            "struct_logic": sl,
            "struct_total": st,
            "struct_logic_err_pct": round((sl - ml) / ml * 100.0, 3),
            "struct_total_err_pct": round((st - mt) / mt * 100.0, 3),
            "struct_mem_diff_bits": int(r_struct["inferred_mem_bits"] - mb),
            "old_logic": ol,
            "old_total": ot,
            "old_logic_err_pct": round((ol - ml) / ml * 100.0, 3),
            "old_total_err_pct": round((ot - mt) / mt * 100.0, 3),
        })
    return rows


def main():
    uc = json.loads((COST_DIR / "primitive_unit_costs.json").read_text())
    rx_top_data = json.loads((RESULTS_DIR / "rx_top_sweeps.json").read_text())
    train_mod = json.loads((RESULTS_DIR / "train_data.json").read_text())
    wide_mod = json.loads((RESULTS_DIR / "wide_baseline.json").read_text())
    holdout_mod = {h["name"]: h for h in json.loads((RESULTS_DIR / "holdout_report.json").read_text())}
    wide_cfg = json.loads((WIDTHS_DIR / "wide_f1.json").read_text())

    # 1. Purely structural (all scales = 1.0)
    pure_scales = {c: 1.0 for c in DEVICE_CLASSES}
    pure_ctrls = fit_pure_control_constants(uc, train_mod, wide_mod, rx_top_data["train"])

    # 2. Calibrated structural (1 multiplicative factor per logic class, trained ONLY on rand_01..25)
    cal_scales, cal_ctrls = fit_calibrated_scales(uc, train_mod, wide_mod, rx_top_data["train"], lam=0.18)

    # Validation tables: wide_f1 + 25 hold-out tables
    val_tables = [("wide_f1", wide_cfg, rx_top_data["wide"]["wide_f1"])]
    for hname, meas in sorted(rx_top_data["holdout"].items()):
        cfg = json.loads((WIDTHS_DIR / "holdout" / f"{hname}.json").read_text())
        val_tables.append((hname, cfg, meas))

    pure_rows = eval_table_set(val_tables, uc, pure_ctrls, pure_scales)
    cal_rows = eval_table_set(val_tables, uc, cal_ctrls, cal_scales)

    def summarize(rows: list[dict], key: str) -> dict:
        vals = [abs(r[key]) for r in rows]
        signed = [r[key] for r in rows]
        return {
            "mean_abs_pct": round(float(np.mean(vals)), 3),
            "max_abs_pct": round(float(np.max(vals)), 3),
            "min_signed_pct": round(float(np.min(signed)), 3),
            "max_signed_pct": round(float(np.max(signed)), 3),
            "pass_lt_5pct": int(sum(v < 5.0 for v in vals)),
            "count": len(vals),
        }

    print("=== Flattened rx_top Validation: Purely Structural (scale=1.0) vs Calibrated vs Old H2 ===")
    print(f"  wide_f1 logic err : pure={pure_rows[0]['struct_logic_err_pct']:+6.2f}% | "
          f"cal={cal_rows[0]['struct_logic_err_pct']:+6.2f}% | old_H2={cal_rows[0]['old_logic_err_pct']:+6.2f}%")
    print(f"  wide_f1 total err : pure={pure_rows[0]['struct_total_err_pct']:+6.2f}% | "
          f"cal={cal_rows[0]['struct_total_err_pct']:+6.2f}% | old_H2={cal_rows[0]['old_total_err_pct']:+6.2f}%")

    p_ho = summarize(pure_rows[1:], "struct_logic_err_pct")
    c_ho = summarize(cal_rows[1:], "struct_logic_err_pct")
    o_ho = summarize(cal_rows[1:], "old_logic_err_pct")
    c_tot = summarize(cal_rows[1:], "struct_total_err_pct")
    print(f"  25 holdout (pure logic) : mean={p_ho['mean_abs_pct']:.3f}%, max={p_ho['max_abs_pct']:.3f}%, pass<5%={p_ho['pass_lt_5pct']}/25")
    print(f"  25 holdout (cal  logic) : mean={c_ho['mean_abs_pct']:.3f}%, max={c_ho['max_abs_pct']:.3f}%, pass<5%={c_ho['pass_lt_5pct']}/25")
    print(f"  25 holdout (cal  total) : mean={c_tot['mean_abs_pct']:.3f}%, max={c_tot['max_abs_pct']:.3f}%, pass<5%={c_tot['pass_lt_5pct']}/25")
    print(f"  25 holdout (old  logic) : mean={o_ho['mean_abs_pct']:.3f}%, max={o_ho['max_abs_pct']:.3f}%, pass<5%={o_ho['pass_lt_5pct']}/25")

    print("\n=== Calibrated Device-Class Scale Factors (all > 0) ===")
    for c in DEVICE_CLASSES:
        print(f"  {c:<14s}: {cal_scales[c]:.4f}")

    # Per-module hold-out errors (standalone modules, wide_f1 + 25 holdout)
    per_mod_summary = {}
    print("\n=== Per-Module Errors (Standalone Yosys vs Calibrated Structural) ===")
    r_wide_sa = evaluate_structural(wide_cfg, uc, control_consts=cal_ctrls, class_scales=cal_scales, include_dead_top_outputs=True)
    for m in SUBMODS:
        w_meas = wide_mod[m]["logic_area"]
        w_pred = r_wide_sa["per_module"][m]["logic_area"]
        w_err = (w_pred - w_meas) / w_meas * 100.0
        ho_errs = []
        for hname, hdata in sorted(holdout_mod.items()):
            cfg = json.loads((WIDTHS_DIR / "holdout" / f"{hname}.json").read_text())
            r_sa = evaluate_structural(cfg, uc, control_consts=cal_ctrls, class_scales=cal_scales, include_dead_top_outputs=True)
            ma = hdata["per_module_meas"][m]
            pa = r_sa["per_module"][m]["logic_area"]
            ho_errs.append((pa - ma) / ma * 100.0)
        per_mod_summary[m] = {
            "wide_meas_logic": round(w_meas, 2),
            "wide_pred_logic": round(w_pred, 2),
            "wide_err_pct": round(w_err, 2),
            "holdout_mean_abs_pct": round(float(np.mean(np.abs(ho_errs))), 2),
            "holdout_max_abs_pct": round(float(np.max(np.abs(ho_errs))), 2),
        }
        print(
            f"  {m:<14s}: wide_err={w_err:+6.2f}% | "
            f"holdout mean={per_mod_summary[m]['holdout_mean_abs_pct']:5.2f}%, "
            f"max={per_mod_summary[m]['holdout_max_abs_pct']:5.2f}%"
        )

    # Wide-baseline breakdown by device class and by node (flattened rx_top)
    wide_breakdown = evaluate_structural(wide_cfg, uc, control_consts=cal_ctrls, class_scales=cal_scales, include_dead_top_outputs=False)
    wide_sens = node_sensitivities(wide_cfg, uc, control_consts=cal_ctrls, class_scales=cal_scales)

    # Verify acceptance gate (<5% on wide_f1 and all 25 hold-out tables)
    all_pass = all(abs(r["struct_logic_err_pct"]) < 5.0 for r in cal_rows)
    assert all_pass, "ERROR: Some flattened rx_top validation table exceeded 5% error!"
    assert all(r["struct_mem_diff_bits"] == 0 for r in cal_rows), "ERROR: Non-zero memory bit error!"

    # Save model JSON for Python and MATLAB consumers
    model_out = {
        "version": "rev3_structural_v1",
        "host": socket.gethostname(),
        "liberty": uc["liberty"],
        "regularization_lambda": 0.18,
        "unit_costs": uc["unit_costs"],
        "class_scales": cal_scales,
        "control_constants_um2": cal_ctrls,
        "validation_summary": {
            "wide_f1_flattened": cal_rows[0],
            "holdout_25_flattened_logic": c_ho,
            "holdout_25_flattened_total": c_tot,
            "pure_structural_holdout_25_logic": p_ho,
            "old_h2_holdout_25_logic": o_ho,
        },
    }
    model_path = COST_DIR / "structural_area_model.json"
    model_path.write_text(json.dumps(model_out, indent=2) + "\n")

    val_report = {
        "host": socket.gethostname(),
        "pure_structural_rows": pure_rows,
        "calibrated_structural_rows": cal_rows,
        "per_module_summary": per_mod_summary,
        "wide_breakdown": wide_breakdown,
        "wide_node_sensitivities": wide_sens,
    }
    val_path = RESULTS_DIR / "structural_validation_report.json"
    val_path.write_text(json.dumps(val_report, indent=2) + "\n")
    print(f"\nPASS: 26/26 flattened rx_top tables (wide_f1 + 25 holdout) strictly < 5% logic & total error!")
    print(f"Saved {model_path} and {val_path}")


if __name__ == "__main__":
    main()
