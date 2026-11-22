#!/usr/bin/env python3
"""Calibrated sky130 area cost function for the streaming CDMA receiver (H2).

Callable from Python (import `estimate_area`) or CLI:
    python3 hardware/link/cost/link_area_model.py hardware/link/widths/wide_f1.json

Returns logic area (sky130 standard cells, excluding $mem_v2 RAMs), inferred RAM
bit count and FF-equivalent storage area separately, total area, and per-module breakdown.
"""
import argparse
import json
from pathlib import Path

COST_DIR = Path(__file__).resolve().parent
MODEL_JSON = COST_DIR / "area_model.json"


def _w(cfg: dict, node: str) -> float:
    return float(cfg["nodes"][node][0])


def _f(cfg: dict, node: str) -> float:
    return float(cfg["nodes"][node][1])


def _i(cfg: dict, node: str) -> float:
    return float(cfg["nodes"][node][0] - cfg["nodes"][node][1] - 1)


def _w_eff_chain(cfg: dict, src: str, dst: str) -> float:
    return 1.0 + min(_i(cfg, src), _i(cfg, dst)) + min(_f(cfg, src), _f(cfg, dst))


def _features(module: str, cfg: dict) -> list[float]:
    vit = cfg["vit"]
    if module == "rx_pn_gen":
        return [1.0]
    if module == "rx_agc":
        w_adc = _w(cfg, "adc.out")
        w_det = _w(cfg, "agc.detector")
        w_det_eff = _w_eff_chain(cfg, "adc.out", "agc.detector")
        w_sq = _w(cfg, "agc.sq")
        w_acc = _w(cfg, "agc.acc")
        df_sq_acc = abs(_f(cfg, "agc.sq") - _f(cfg, "agc.acc"))
        return [1.0, w_adc, w_det, w_det_eff, w_det_eff * w_det_eff, w_sq, w_acc, df_sq_acc]
    if module == "rx_mf":
        w_adc = _w(cfg, "adc.out")
        w_in = _w(cfg, "mf.input")
        w_in_eff = _w_eff_chain(cfg, "adc.out", "mf.input")
        w_coef_eff = 1.0 + _f(cfg, "mf.coef")
        w_prod = _w(cfg, "mf.product")
        w_acc = _w(cfg, "mf.acc")
        w_out = _w(cfg, "mf.out")
        df_pa = abs(_f(cfg, "mf.product") - _f(cfg, "mf.acc"))
        return [1.0, w_adc, w_in, w_in_eff, w_coef_eff, w_in_eff * w_coef_eff, w_prod, w_acc, w_out, df_pa]
    if module == "rx_delay_buf":
        return [1.0, _w(cfg, "mf.out")]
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
        return [
            1.0, w_mf, w_in_eff, w_des, w_coh, w_scl, w_scl * w_scl,
            w_sq, w_inst, w_diff, w_step, w_avg, w_flr,
        ]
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
        return [
            1.0, w_mf, w_in_eff, w_des,
            w_pacc, w_psh, w_pc_eff, w_psym,
            w_racc, w_rsh, w_rc_eff, w_rsym,
            max(w_psh, w_rsh) * max(w_pc_eff, w_rc_eff),
        ]
    if module == "rx_pilot_ma":
        return [
            1.0,
            _w(cfg, "pilot.sym"),
            _w(cfg, "pilot.maAcc"),
            _w(cfg, "pilot.hHat"),
            _w(cfg, "rake.sym"),
            abs(_f(cfg, "pilot.sym") - _f(cfg, "pilot.maAcc")),
        ]
    if module == "rx_mrc_deint":
        w_hhat = _w(cfg, "pilot.hHat")
        w_rsym = _w(cfg, "rake.sym")
        return [
            1.0, w_hhat, w_rsym, w_hhat * w_rsym,
            _w(cfg, "rake.weighted"),
            _w(cfg, "rake.mrc"),
            _w(cfg, "rake.repAcc"),
            _w(cfg, "rake.soft"),
            float(vit["q"]),
        ]
    if module == "rx_viterbi":
        return [
            1.0,
            float(vit["q"]),
            float(vit["branchWidth"]),
            float(vit["metricWidth"]),
            float(vit.get("depth") or 192),
        ]
    raise ValueError(f"Unknown module: {module}")


def inferred_mem_bits(module: str, cfg: dict) -> int:
    """Exact inferred $mem_v2 RAM bit count per module as a function of widths."""
    vit = cfg["vit"]
    if module == "rx_delay_buf":
        return 96 * 2 * int(cfg["nodes"]["mf.out"][0])
    if module == "rx_searcher":
        return 64 * (
            2 * int(cfg["nodes"]["search.cohAcc"][0])
            + int(cfg["nodes"]["search.instEnergy"][0])
            + int(cfg["nodes"]["search.avgEnergy"][0])
        )
    if module == "rx_pilot_ma":
        return (
            254 * (2 * int(cfg["nodes"]["pilot.sym"][0]) + 17)
            + 126 * (2 * int(cfg["nodes"]["rake.sym"][0]) + 1)
        )
    if module == "rx_mrc_deint":
        return 384 * int(cfg["nodes"]["rake.soft"][0])
    if module == "rx_viterbi":
        q = int(vit["q"])
        bw = int(vit["branchWidth"])
        mw = int(vit["metricWidth"])
        depth = int(vit.get("depth") or 192)
        return 4 * bw + 192 + 512 * (mw + 1) + 256 * depth + 384 * q
    return 0


def estimate_area(width_table: dict | str | Path, model_path: Path = MODEL_JSON) -> dict:
    """Evaluate calibrated sky130 area (um^2) for a width table (path or dict)."""
    if isinstance(width_table, (str, Path)):
        cfg = json.loads(Path(width_table).read_text())
    else:
        cfg = width_table
    model = json.loads(Path(model_path).read_text())
    um2_per_bit = float(model["storage_um2_per_bit"])

    per_module = {}
    total_logic = 0.0
    total_mem_bits = 0
    for mod, entry in model["modules"].items():
        vec = _features(mod, cfg)
        logic = max(0.0, float(sum(c * v for c, v in zip(entry["coeffs"], vec))))
        mbits = inferred_mem_bits(mod, cfg)
        s_area = mbits * um2_per_bit
        per_module[mod] = {
            "logic_area": round(logic, 2),
            "inferred_mem_bits": mbits,
            "storage_area": round(s_area, 2),
            "total_area": round(logic + s_area, 2),
        }
        total_logic += logic
        total_mem_bits += mbits

    total_storage = total_mem_bits * um2_per_bit
    return {
        "name": cfg.get("name", "custom"),
        "logic_area": round(total_logic, 2),
        "inferred_mem_bits": total_mem_bits,
        "storage_area": round(total_storage, 2),
        "total_area": round(total_logic + total_storage, 2),
        "storage_um2_per_bit": um2_per_bit,
        "per_module": per_module,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("width_json", type=Path)
    args = parser.parse_args()
    print(json.dumps(estimate_area(args.width_json), indent=2))


if __name__ == "__main__":
    main()
