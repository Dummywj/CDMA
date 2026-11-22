#!/usr/bin/env python3
"""RTL-derived structural operator inventory and device-level sky130 cost model (Rev 3).

Maps every datapath operator, register, and memory in hardware/link/rtl/rx_*.sv to:
  (module, node, device_class, count, params, label)

Device classes (10):
  adder, multiplier, squarer, const_mul, comparator, quantiser, mux, ff, storage, control
"""
import argparse
from collections import defaultdict
import copy
import json
import math
from pathlib import Path
import re
import subprocess
import sys
import tempfile

COST_DIR = Path(__file__).resolve().parent
ROOT = COST_DIR.parents[2]
RTL_DIR = ROOT / "hardware/link/rtl"
SCRIPTS_DIR = ROOT / "hardware/link/scripts"
WIDTHS_DIR = ROOT / "hardware/link/widths"

sys.path.insert(0, str(SCRIPTS_DIR))
sys.path.insert(0, str(COST_DIR))
from gen_width_pkg import generate_svh  # noqa: E402
from synth_module import MODULE_FILES, _parse_params  # noqa: E402

DEVICE_CLASSES = [
    "adder",
    "multiplier",
    "squarer",
    "const_mul",
    "comparator",
    "quantiser",
    "mux",
    "ff",
    "storage",
    "control",
]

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
    "rx_top_control",
]


def _w(cfg: dict, node: str) -> int:
    return int(cfg["nodes"][node][0])


def _f(cfg: dict, node: str) -> int:
    return int(cfg["nodes"][node][1])


def _i(cfg: dict, node: str) -> int:
    return _w(cfg, node) - _f(cfg, node) - 1


def _w_eff(cfg: dict, src: str, dst: str) -> int:
    """Effective non-constant bit width after fx_quant_s(src -> dst) under Yosys wreduce."""
    return max(2, 1 + min(_i(cfg, src), _i(cfg, dst)) + min(_f(cfg, src), _f(cfg, dst)))


def _add_sum_w(aw: int, af: int, bw: int, bf: int) -> tuple[int, int]:
    max_f = max(af, bf)
    a_ext = aw + (max_f - af)
    b_ext = bw + (max_f - bf)
    return max(a_ext, b_ext) + 1, max_f


def build_inventory(cfg: dict, include_dead_top_outputs: bool = False) -> list[dict]:
    """Return complete structural operator inventory for all 10 receiver modules."""
    ops: list[dict] = []

    def add(mod: str, node: str, cls: str, count: int, params: dict, label: str):
        if count <= 0:
            return
        ops.append({
            "module": mod,
            "node": node,
            "device_class": cls,
            "count": int(count),
            "params": params,
            "label": label,
        })

    def add_fx_add(mod: str, node: str, count: int, aw: int, af: int, bw: int, bf: int, ow: int, of: int, label: str):
        sw, mf = _add_sum_w(aw, af, bw, bf)
        add(mod, node, "adder", count, {"w": sw}, f"{label} (add)")
        add(mod, node, "quantiser", count, {"in_w": sw, "in_f": mf, "out_w": ow, "out_f": of}, f"{label} (quant)")

    # -------------------------------------------------------------------------
    # 1. rx_pn_gen (width-independent control/LFSR)
    # -------------------------------------------------------------------------
    add("rx_pn_gen", "control", "control", 1, {}, "15-bit I/Q LFSRs, 256-chip jump, 48-bit chip counter, 4-stage pipeline")

    # -------------------------------------------------------------------------
    # 2. rx_delay_buf
    # -------------------------------------------------------------------------
    w_mf_out = _w(cfg, "mf.out")
    add("rx_delay_buf", "mf.out", "storage", 1, {"bits": 96 * 2 * w_mf_out}, "rx_delay_ram (96 x 2*W_MF_OUT)")
    add("rx_delay_buf", "mf.out", "mux", 2, {"k": 2, "w": 2 * w_mf_out}, "search/finger output valid-gate muxes")
    add("rx_delay_buf", "control", "control", 1, {}, "warmup/write/read pointers and age arithmetic")

    # -------------------------------------------------------------------------
    # 3. rx_agc
    # -------------------------------------------------------------------------
    w_adc, f_adc = _w(cfg, "adc.out"), _f(cfg, "adc.out")
    w_det, f_det = _w(cfg, "agc.detector"), _f(cfg, "agc.detector")
    w_det_eff = _w_eff(cfg, "adc.out", "agc.detector")
    w_sq, f_sq = _w(cfg, "agc.sq"), _f(cfg, "agc.sq")
    w_acc, f_acc = _w(cfg, "agc.acc"), _f(cfg, "agc.acc")
    w_th = max(_w(cfg, "agc.threshLo"), _w(cfg, "agc.threshHi"))
    cmp_w = max(w_acc, w_th)

    add("rx_agc", "agc.detector", "quantiser", 2, {"in_w": w_adc, "in_f": f_adc, "out_w": w_det, "out_f": f_det}, "det_quant_i/q")
    add("rx_agc", "agc.detector", "ff", 2, {"w": w_det, "ff_type": "dffe"}, "det_i, det_q regs")
    add("rx_agc", "agc.detector", "mux", 1, {"k": 2, "w": w_det}, "operand I/Q mux")
    add("rx_agc", "agc.sq", "squarer", 1, {"w": w_det_eff}, "operand * operand squarer")
    add("rx_agc", "agc.sq", "ff", 1, {"w": 2 * w_det, "ff_type": "dffe"}, "i_squared reg")
    add("rx_agc", "agc.sq", "adder", 1, {"w": 2 * w_det + 1}, "sum_squared = i_squared + square")
    add("rx_agc", "agc.sq", "quantiser", 1, {"in_w": 2 * w_det + 1, "in_f": 2 * f_det, "out_w": w_sq, "out_f": f_sq}, "power_quant")
    add("rx_agc", "agc.sq", "ff", 1, {"w": w_sq, "ff_type": "dffe"}, "sample_power reg")
    add_fx_add("rx_agc", "agc.acc", 1, w_acc, f_acc, w_sq, f_sq, w_acc, f_acc, "energy_accumulate")
    add("rx_agc", "agc.acc", "ff", 1, {"w": w_acc, "ff_type": "sdffe"}, "energy acc reg")
    add("rx_agc", "agc.acc", "comparator", 2, {"w": cmp_w}, "next_energy <= THRESH_LO / >= THRESH_HI")
    add("rx_agc", "control", "control", 1, {}, "AGC FSM, 10-bit block_count, 7-bit gain_idx")

    # -------------------------------------------------------------------------
    # 4. rx_mf
    # -------------------------------------------------------------------------
    w_mf_in, f_mf_in = _w(cfg, "mf.input"), _f(cfg, "mf.input")
    w_mf_in_eff = _w_eff(cfg, "adc.out", "mf.input")
    w_mf_coef, f_mf_coef = _w(cfg, "mf.coef"), _f(cfg, "mf.coef")
    # |h_k| < 0.5 for all 48 IS-95 taps -> effective non-sign-extended width is min(W_MF_COEF, 1 + F_MF_COEF)
    w_mf_coef_eff = min(w_mf_coef, max(2, 1 + f_mf_coef))
    w_mf_prod, f_mf_prod = _w(cfg, "mf.product"), _f(cfg, "mf.product")
    w_mf_acc, f_mf_acc = _w(cfg, "mf.acc"), _f(cfg, "mf.acc")
    f_mf_out = _f(cfg, "mf.out")

    add("rx_mf", "mf.input", "quantiser", 2, {"in_w": w_adc, "in_f": f_adc, "out_w": w_mf_in, "out_f": f_mf_in}, "input_quant_i/q")
    add("rx_mf", "mf.input", "ff", 2, {"w": w_mf_in, "ff_type": "dffe"}, "current_i/q regs")
    add("rx_mf", "mf.input", "ff", 94, {"w": w_mf_in, "ff_type": "sdffe"}, "delay_i/q[0..46] 47-tap shift reg")
    add("rx_mf", "mf.input", "mux", 6, {"k": 16, "w": w_mf_in}, "3 lanes x I/Q 16:1 tap-group sample muxes")
    add("rx_mf", "mf.product", "const_mul", 6, {"wa": w_mf_in_eff, "wc_eff": w_mf_coef_eff, "variant": "mux16"}, "3 lanes x I/Q 16-tap IS-95 constant-table multipliers")
    add("rx_mf", "mf.product", "quantiser", 6, {"in_w": w_mf_in_eff + w_mf_coef_eff, "in_f": f_mf_in + f_mf_coef, "out_w": w_mf_prod, "out_f": f_mf_prod}, "mul_i/q output quantisers")
    add_fx_add("rx_mf", "mf.acc", 6, w_mf_acc, f_mf_acc, w_mf_prod, f_mf_prod, w_mf_acc, f_mf_acc, "3 lanes x I/Q tap accumulators")
    add("rx_mf", "mf.acc", "ff", 2, {"w": w_mf_acc, "ff_type": "sdffe"}, "acc_i/q regs")
    add("rx_mf", "mf.out", "quantiser", 2, {"in_w": w_mf_acc, "in_f": f_mf_acc, "out_w": w_mf_out, "out_f": f_mf_out}, "out_quant_i/q")
    add("rx_mf", "mf.out", "ff", 2, {"w": w_mf_out, "ff_type": "sdffe"}, "mf_i/q output regs")
    add("rx_mf", "control", "control", 1, {}, "tap_group counter, busy/valid FSM")

    # -------------------------------------------------------------------------
    # 5. rx_searcher
    # -------------------------------------------------------------------------
    w_s_in, f_s_in = _w(cfg, "search.input"), _f(cfg, "search.input")
    w_s_in_eff = _w_eff(cfg, "mf.out", "search.input")
    w_s_des, f_s_des = _w(cfg, "search.despread"), _f(cfg, "search.despread")
    w_s_coh, f_s_coh = _w(cfg, "search.cohAcc"), _f(cfg, "search.cohAcc")
    w_s_scl, f_s_scl = _w(cfg, "search.cohScaled"), _f(cfg, "search.cohScaled")
    w_s_sq, f_s_sq = _w(cfg, "search.sq"), _f(cfg, "search.sq")
    w_s_inst, f_s_inst = _w(cfg, "search.instEnergy"), _f(cfg, "search.instEnergy")
    w_s_diff, f_s_diff = _w(cfg, "search.iirDiff"), _f(cfg, "search.iirDiff")
    w_s_step, f_s_step = _w(cfg, "search.iirStep"), _f(cfg, "search.iirStep")
    w_s_avg, f_s_avg = _w(cfg, "search.avgEnergy"), _f(cfg, "search.avgEnergy")
    w_s_flr, f_s_flr = _w(cfg, "search.floorSum"), _f(cfg, "search.floorSum")
    cmp_f = max(f_s_avg, f_s_flr)
    cmp_aw = w_s_avg + cmp_f - f_s_avg + 10
    cmp_fw = w_s_flr + cmp_f - f_s_flr + 4
    s_cmp_w = max(cmp_aw, cmp_fw)

    add("rx_searcher", "search.cohAcc", "storage", 1, {"bits": 64 * 2 * w_s_coh}, "coh_re/im_ram (64 x 2*W_SRCH_COH)")
    add("rx_searcher", "search.instEnergy", "storage", 1, {"bits": 64 * w_s_inst}, "inst_e_ram (64 x W_SRCH_INST)")
    add("rx_searcher", "search.avgEnergy", "storage", 1, {"bits": 64 * w_s_avg}, "avg_e_ram (64 x W_SRCH_AVG)")

    add("rx_searcher", "search.input", "quantiser", 2, {"in_w": w_mf_out, "in_f": f_mf_out, "out_w": w_s_in, "out_f": f_s_in}, "u_input_re/im")
    add("rx_searcher", "search.despread", "adder", 2, {"w": w_s_in_eff + 1, "is_neg": True}, "PN sign negation (re/im)")
    add("rx_searcher", "search.despread", "mux", 4, {"k": 2, "w": w_s_in_eff + 1}, "PN +/- muxes")
    add_fx_add("rx_searcher", "search.despread", 2, w_s_in_eff + 1, f_s_in, w_s_in_eff + 1, f_s_in, w_s_des, f_s_des, "u_despread_re/im")
    add_fx_add("rx_searcher", "search.cohAcc", 2, w_s_coh, f_s_coh, w_s_des, f_s_des, w_s_coh, f_s_coh, "u_coh_re/im")
    add("rx_searcher", "search.cohScaled", "quantiser", 2, {"in_w": w_s_coh, "in_f": f_s_coh + 10, "out_w": w_s_scl, "out_f": f_s_scl}, "u_scale_re/im (>>10)")
    add("rx_searcher", "search.cohScaled", "ff", 2, {"w": w_s_scl, "ff_type": "dffe"}, "scl_re/im pipeline regs")

    add("rx_searcher", "search.sq", "squarer", 2, {"w": w_s_scl}, "u_sq: scl_re^2, scl_im^2")
    add("rx_searcher", "search.sq", "adder", 1, {"w": 2 * w_s_scl + 1}, "u_sq: re2 + im2")
    add("rx_searcher", "search.sq", "quantiser", 1, {"in_w": 2 * w_s_scl + 1, "in_f": 2 * f_s_scl, "out_w": w_s_sq, "out_f": f_s_sq}, "u_sq quant")
    add("rx_searcher", "search.sq", "ff", 1, {"w": w_s_sq, "ff_type": "dffe"}, "sq_value pipeline reg")

    add_fx_add("rx_searcher", "search.instEnergy", 1, w_s_inst, f_s_inst, w_s_sq, f_s_sq, w_s_inst, f_s_inst, "u_inst")
    add("rx_searcher", "search.avgEnergy", "quantiser", 1, {"in_w": w_s_inst, "in_f": f_s_inst, "out_w": w_s_avg, "out_f": f_s_avg}, "u_avg_seed")
    add_fx_add("rx_searcher", "search.iirDiff", 1, w_s_inst, f_s_inst, w_s_avg, f_s_avg, w_s_diff, f_s_diff, "u_diff (sub)")
    add("rx_searcher", "search.iirStep", "mux", 1, {"k": 4, "w": w_s_diff + 2}, "step_raw shift mux")
    add("rx_searcher", "search.iirStep", "quantiser", 1, {"in_w": w_s_diff + 2, "in_f": f_s_diff + 3, "out_w": w_s_step, "out_f": f_s_step}, "u_step")
    add_fx_add("rx_searcher", "search.avgEnergy", 1, w_s_avg, f_s_avg, w_s_step, f_s_step, w_s_avg, f_s_avg, "u_iir")
    add("rx_searcher", "search.avgEnergy", "mux", 1, {"k": 2, "w": w_s_avg}, "avg_energy seed/update mux")

    add_fx_add("rx_searcher", "search.floorSum", 1, w_s_flr, f_s_flr, w_s_avg, f_s_avg, w_s_flr, f_s_flr, "u_floor")
    add("rx_searcher", "search.floorSum", "ff", 1, {"w": w_s_flr, "ff_type": "sdffe"}, "floor_sum reg")
    add("rx_searcher", "search.avgEnergy", "ff", 4, {"w": w_s_avg, "ff_type": "sdffe"}, "peak0_e, peak1_e, work_e0, work_e1 regs")
    add("rx_searcher", "search.avgEnergy", "mux", 4, {"k": 2, "w": w_s_avg}, "current_e, candidate_e, weaker_e, threshold_e muxes")
    add("rx_searcher", "search.avgEnergy", "multiplier", 1, {"wa": w_s_avg, "wb": 8}, "counted_energy = threshold_e * floor_count")
    add("rx_searcher", "search.floorSum", "adder", 4, {"w": s_cmp_w}, "scaled_floor * 11 and * 13 shift-adds")
    add("rx_searcher", "search.avgEnergy", "adder", 2, {"w": w_s_avg + 5}, "ref_cur (*17) and reass_min (*5) shift-adds")
    add("rx_searcher", "search.avgEnergy", "comparator", 4, {"w": w_s_avg}, "peak0/peak1/weaker/drop_close comparators")
    add("rx_searcher", "search.avgEnergy", "comparator", 2, {"w": w_s_avg + 5}, "refine and reassign comparators")
    add("rx_searcher", "search.floorSum", "comparator", 2, {"w": s_cmp_w}, "unlock and lock cross-multiply comparators")
    add("rx_searcher", "control", "control", 1, {}, "Searcher scan & 9-state finger-manager FSM/counters")

    # -------------------------------------------------------------------------
    # 6. rx_fingers
    # -------------------------------------------------------------------------
    w_f_in, f_f_in = _w(cfg, "finger.input"), _f(cfg, "finger.input")
    w_f_in_eff = _w_eff(cfg, "mf.out", "finger.input")
    w_f_des, f_f_des = _w(cfg, "finger.despread"), _f(cfg, "finger.despread")
    w_p_acc, f_p_acc = _w(cfg, "pilot.acc"), _f(cfg, "pilot.acc")
    w_p_sh, f_p_sh = _w(cfg, "pilot.shift"), _f(cfg, "pilot.shift")
    w_p_c, f_p_c = _w(cfg, "pilot.scaleCoef"), _f(cfg, "pilot.scaleCoef")
    w_p_sym, f_p_sym = _w(cfg, "pilot.sym"), _f(cfg, "pilot.sym")
    w_r_acc, f_r_acc = _w(cfg, "rake.acc"), _f(cfg, "rake.acc")
    w_r_sh, f_r_sh = _w(cfg, "rake.shift"), _f(cfg, "rake.shift")
    w_r_c, f_r_c = _w(cfg, "rake.scaleCoef"), _f(cfg, "rake.scaleCoef")
    w_r_sym, f_r_sym = _w(cfg, "rake.sym"), _f(cfg, "rake.sym")

    mul_a = max(w_p_sh, w_r_sh)
    w_pc_eff = min(w_p_c, max(2, 1 + f_p_c))
    w_rc_eff = min(w_r_c, max(2, 2 + f_r_c))
    mul_b_eff = max(w_pc_eff, w_rc_eff)
    mul_b_raw = max(w_p_c, w_r_c)

    add("rx_fingers", "finger.input", "quantiser", 2, {"in_w": w_mf_out, "in_f": f_mf_out, "out_w": w_f_in, "out_f": f_f_in}, "u_input_i/q")
    add("rx_fingers", "finger.despread", "adder", 2, {"w": w_f_in_eff + 1, "is_neg": True}, "PN sign negation")
    add("rx_fingers", "finger.despread", "adder", 2, {"w": w_f_in_eff + 2}, "pn_i = ii+qq, pn_q = qi-iq")
    add("rx_fingers", "finger.despread", "quantiser", 2, {"in_w": w_f_in_eff + 2, "in_f": f_f_in, "out_w": w_f_des, "out_f": f_f_des}, "u_despread_i/q")
    add("rx_fingers", "finger.despread", "adder", 2, {"w": w_f_des + 1, "is_neg": True}, "Walsh sign negation (I/Q)")
    add("rx_fingers", "finger.despread", "mux", 4, {"k": 2, "w": w_f_des + 1}, "pilot/traffic Walsh sign muxes")

    add_fx_add("rx_fingers", "pilot.acc", 2, w_p_acc, f_p_acc, w_f_des + 1, f_f_des, w_p_acc, f_p_acc, "u_pil_acc_i/q")
    add_fx_add("rx_fingers", "rake.acc", 2, w_r_acc, f_r_acc, w_f_des + 1, f_f_des, w_r_acc, f_r_acc, "u_rk_acc_i/q")
    add("rx_fingers", "pilot.acc", "ff", 4, {"w": w_p_acc, "ff_type": "dffe"}, "pil_acc_i/q (2 fingers)")
    add("rx_fingers", "rake.acc", "ff", 4, {"w": w_r_acc, "ff_type": "dffe"}, "rk_acc_i/q (2 fingers)")
    add("rx_fingers", "pilot.acc", "mux", 4, {"k": 2, "w": w_p_acc}, "pil_acc finger/IQ read muxes")
    add("rx_fingers", "rake.acc", "mux", 4, {"k": 2, "w": w_r_acc}, "rk_acc finger/IQ read muxes")

    add("rx_fingers", "pilot.shift", "quantiser", 1, {"in_w": w_p_acc, "in_f": f_p_acc + 6, "out_w": w_p_sh, "out_f": f_p_sh}, "u_pil_shift (>>6)")
    add("rx_fingers", "rake.shift", "quantiser", 1, {"in_w": w_r_acc, "in_f": f_r_acc + 6, "out_w": w_r_sh, "out_f": f_r_sh}, "u_rk_shift (>>6)")
    add("rx_fingers", "pilot.sym", "mux", 1, {"k": 2, "w": mul_a}, "shared mul_signal mux")
    add("rx_fingers", "pilot.sym", "const_mul", 1, {"wa": mul_a, "wc_eff": mul_b_eff, "variant": "mux4"}, "shared 4-const scale multiplier")
    add("rx_fingers", "pilot.sym", "quantiser", 1, {"in_w": mul_a + mul_b_raw, "in_f": f_p_sh + f_p_c, "out_w": w_p_sym, "out_f": f_p_sym}, "u_pil_scale")
    add("rx_fingers", "rake.sym", "quantiser", 1, {"in_w": mul_a + mul_b_raw, "in_f": f_r_sh + f_r_c, "out_w": w_r_sym, "out_f": f_r_sym}, "u_rk_scale")
    add("rx_fingers", "pilot.sym", "ff", 4, {"w": w_p_sym, "ff_type": "dffe"}, "pilot_i/q output regs (2 fingers)")
    add("rx_fingers", "rake.sym", "ff", 4, {"w": w_r_sym, "ff_type": "dffe"}, "traffic_i/q output regs (2 fingers)")
    add("rx_fingers", "control", "control", 1, {}, "Finger FSM, chip_index, 256-bit latched Walsh regs")

    # -------------------------------------------------------------------------
    # 7. rx_pilot_ma
    # -------------------------------------------------------------------------
    w_p_ma, f_p_ma = _w(cfg, "pilot.maAcc"), _f(cfg, "pilot.maAcc")
    w_hhat, f_hhat = _w(cfg, "pilot.hHat"), _f(cfg, "pilot.hHat")

    add("rx_pilot_ma", "pilot.sym", "storage", 1, {"bits": 254 * (2 * w_p_sym + 17)}, "pilot_ram (254 x (2*W_PIL_SYM+17))")
    add("rx_pilot_ma", "rake.sym", "storage", 1, {"bits": 126 * (2 * w_r_sym + 1)}, "traffic_ram (126 x (2*W_RK_SYM+1))")

    add("rx_pilot_ma", "pilot.sym", "ff", 4, {"w": w_p_sym, "ff_type": "dffe"}, "current_i/q (2 fingers; pilot_read absorbed in pilot_ram)")
    add("rx_pilot_ma", "rake.sym", "ff", 8, {"w": w_r_sym, "ff_type": "dffe"}, "current_traffic (4) + aligned_i/q (4); traffic_read absorbed in traffic_ram")
    add("rx_pilot_ma", "pilot.maAcc", "ff", 8, {"w": w_p_ma, "ff_type": "sdffe"}, "active_i/q (4) + next_i/q (4)")
    add("rx_pilot_ma", "pilot.maAcc", "ff", 2, {"w": w_p_ma, "ff_type": "dffe"}, "staged_i/q (2)")
    add("rx_pilot_ma", "pilot.hHat", "ff", 4, {"w": w_hhat, "ff_type": "dffe"}, "hhat_i/q output regs (2 fingers)")

    add("rx_pilot_ma", "pilot.maAcc", "adder", 2, {"w": w_p_sym + 1, "is_neg": True}, "outgoing pilot negation")
    add("rx_pilot_ma", "pilot.maAcc", "mux", 4, {"k": 4, "w": w_p_ma}, "add_a_i/q + output_i/q muxes")
    add("rx_pilot_ma", "pilot.sym", "mux", 4, {"k": 2, "w": w_p_sym}, "add_b_i/q + finger select muxes")
    add_fx_add("rx_pilot_ma", "pilot.maAcc", 2, w_p_ma, f_p_ma, w_p_sym + 1, f_p_sym, w_p_ma, f_p_ma, "u_sum_i/q")
    add("rx_pilot_ma", "pilot.hHat", "quantiser", 2, {"in_w": w_p_ma, "in_f": f_p_ma + 7, "out_w": w_hhat, "out_f": f_hhat}, "u_hhat_i/q (>>7)")
    add("rx_pilot_ma", "control", "control", 1, {}, "Pilot MA FSM, ring pointers, 17-bit segment tag regs")

    # -------------------------------------------------------------------------
    # 8. rx_mrc_deint
    # -------------------------------------------------------------------------
    w_wgt, f_wgt = _w(cfg, "rake.weighted"), _f(cfg, "rake.weighted")
    w_mrc, f_mrc = _w(cfg, "rake.mrc"), _f(cfg, "rake.mrc")
    w_rep, f_rep = _w(cfg, "rake.repAcc"), _f(cfg, "rake.repAcc")
    w_soft, f_soft = _w(cfg, "rake.soft"), _f(cfg, "rake.soft")

    prod_w = w_hhat + w_r_sym
    prod_f = f_hhat + f_r_sym
    acc_f = max(f_mrc, f_wgt, f_rep, f_soft)
    acc_aw = max(w_mrc + acc_f - f_mrc, w_rep + acc_f - f_rep)
    acc_bw = max(w_wgt + acc_f - f_wgt, w_soft + acc_f - f_soft)
    acc_w = max(acc_aw, acc_bw) + 1

    add("rx_mrc_deint", "rake.soft", "storage", 1, {"bits": 384 * w_soft}, "deint_ram (384 x W_RK_SOFT)")
    add("rx_mrc_deint", "pilot.hHat", "ff", 4, {"w": w_hhat, "ff_type": "dffe"}, "saved_hi/hq (2 fingers)")
    add("rx_mrc_deint", "rake.sym", "ff", 4, {"w": w_r_sym, "ff_type": "dffe"}, "saved_zi/zq (2 fingers)")
    add("rx_mrc_deint", "pilot.hHat", "mux", 1, {"k": 4, "w": w_hhat}, "mul_h finger/IQ mux")
    add("rx_mrc_deint", "rake.sym", "mux", 1, {"k": 4, "w": w_r_sym}, "mul_z finger/IQ mux")
    add("rx_mrc_deint", "rake.weighted", "multiplier", 1, {"wa": w_hhat, "wb": w_r_sym}, "mul_h * mul_z")
    add("rx_mrc_deint", "rake.weighted", "ff", 1, {"w": prod_w, "ff_type": "dffe"}, "real_product reg")
    add("rx_mrc_deint", "rake.weighted", "adder", 1, {"w": prod_w + 1}, "product_sum = real_product + product")
    add("rx_mrc_deint", "rake.weighted", "quantiser", 1, {"in_w": prod_w + 1, "in_f": prod_f, "out_w": w_wgt, "out_f": f_wgt}, "u_weighted")

    add("rx_mrc_deint", "rake.mrc", "ff", 1, {"w": w_mrc, "ff_type": "dffe"}, "mrc_acc reg")
    add("rx_mrc_deint", "rake.repAcc", "ff", 1, {"w": w_rep, "ff_type": "dffe"}, "rep_acc reg")
    add("rx_mrc_deint", "rake.mrc", "mux", 2, {"k": 2, "w": acc_w}, "shared acc_a/acc_b muxes")
    add("rx_mrc_deint", "rake.mrc", "adder", 1, {"w": acc_w}, "shared acc_sum = acc_a + acc_b")
    add("rx_mrc_deint", "rake.mrc", "quantiser", 1, {"in_w": acc_w, "in_f": acc_f, "out_w": w_mrc, "out_f": f_mrc}, "u_mrc_acc")
    add("rx_mrc_deint", "rake.repAcc", "quantiser", 1, {"in_w": acc_w, "in_f": acc_f, "out_w": w_rep, "out_f": f_rep}, "u_rep_acc")
    add("rx_mrc_deint", "rake.soft", "quantiser", 1, {"in_w": w_mrc, "in_f": f_mrc, "out_w": w_soft, "out_f": f_soft}, "u_mrc_soft")
    add("rx_mrc_deint", "rake.soft", "quantiser", 1, {"in_w": w_rep, "in_f": f_rep, "out_w": w_soft, "out_f": f_soft}, "u_rep_soft")
    add("rx_mrc_deint", "rake.soft", "ff", 1 if include_dead_top_outputs else 0, {"w": w_soft, "ff_type": "dffe"}, "mrc_soft (standalone only; deint_read absorbed in deint_ram)")
    add("rx_mrc_deint", "rake.soft", "mux", 1, {"k": 2, "w": w_soft}, "soft_out R=1 bypass mux")
    add("rx_mrc_deint", "control", "control", 1, {}, "MRC/deinterleaver FSM, row/col/read_index counters")

    # -------------------------------------------------------------------------
    # 9. rx_viterbi
    # -------------------------------------------------------------------------
    vit = cfg["vit"]
    vq = int(vit["q"])
    vsh = int(vit["shift"])
    vbw = int(vit["branchWidth"])
    vmw = int(vit["metricWidth"])
    vdepth = min(192, int(vit.get("depth") or 192))
    path_sum_w = max(vbw, vmw) + 1
    soft_frac = f_soft - vsh

    add("rx_viterbi", "vit.soft", "storage", 1, {"bits": 384 * vq}, "vit_in_even/odd (2 x 192 x VIT_Q)")
    add("rx_viterbi", "vit.branch", "storage", 1, {"bits": 4 * vbw}, "branch_metric (4 x VIT_BW)")
    add("rx_viterbi", "vit.path", "storage", 1, {"bits": 512 * (vmw + 1)}, "pm_raw/even/odd (512 x (VIT_MW+1))")
    add("rx_viterbi", "vit.depth", "storage", 1, {"bits": 256 * vdepth}, "surv_ram (256 x VIT_TB_DEPTH)")
    add("rx_viterbi", "control", "storage", 1, {"bits": 192}, "dec_buf (192 x 1)")

    add("rx_viterbi", "vit.soft", "adder", 1, {"w": w_soft + 1, "is_neg": True}, "neg_soft = -soft_in")
    add("rx_viterbi", "vit.soft", "quantiser", 1, {
        "in_w": w_soft + 1,
        "in_f": soft_frac if soft_frac < 0 else 0,
        "out_w": vq,
        "out_f": 0,
    }, "u_soft_clip")
    add("rx_viterbi", "vit.branch", "adder", 1, {"w": vbw}, "bm_next = cost_a + cost_b")
    add("rx_viterbi", "vit.path", "adder", 2, {"w": path_sum_w}, "ACS sum_even, sum_odd")
    add("rx_viterbi", "vit.path", "adder", 1, {"w": vmw}, "normalized_metric = raw_metric - min_metric")
    add("rx_viterbi", "vit.path", "comparator", 2, {"w": vmw}, "ACS metric_odd < metric_even & min_metric update")
    add("rx_viterbi", "vit.path", "mux", 3, {"k": 2, "w": vmw}, "ACS sat/pick muxes")
    add("rx_viterbi", "vit.path", "ff", 1, {"w": vmw, "ff_type": "dffe"}, "min_metric reg")
    add("rx_viterbi", "control", "control", 1, {}, "Viterbi 7-state FSM, trellis XORs, traceback counters")

    # -------------------------------------------------------------------------
    # 10. rx_top_control (top-level glue & Walsh/frame config pipeline)
    # -------------------------------------------------------------------------
    add("rx_top_control", "control", "control", 1, {}, "Top-level timing strobes, 4x128b Walsh & frame_cfg pipeline regs")

    return ops


def op_unit_area(op: dict, unit_costs: dict) -> float:
    """Compute standalone sky130 area (um^2) of one inventory entry (count * unit_cost)."""
    cls = op["device_class"]
    cnt = op["count"]
    p = op["params"]
    uc = unit_costs["unit_costs"]

    if cls == "adder":
        c0, c1 = uc["adder"]["coeffs"]
        base = c0 + c1 * p["w"]
        if p.get("is_neg"):
            base *= uc["negator_to_adder_ratio"]
        return cnt * base

    if cls == "multiplier":
        c0, c1, c2 = uc["multiplier"]["coeffs"]
        wa, wb = p["wa"], p["wb"]
        return cnt * (c0 + c1 * wa * wb + c2 * (wa + wb))

    if cls == "squarer":
        c0, c1, c2 = uc["squarer"]["coeffs"]
        w = p["w"]
        return cnt * (c0 + c1 * w * w + c2 * w)

    if cls == "const_mul":
        key = "const_mul_mux16" if p.get("variant") == "mux16" else "const_mul_mux4"
        c0, c1, c2, c3 = uc[key]["coeffs"]
        wa, wc = p["wa"], p["wc_eff"]
        return cnt * (c0 + c1 * wa * wc + c2 * wa + c3 * wc)

    if cls == "comparator":
        c0, c1 = uc["comparator"]["coeffs"]
        return cnt * (c0 + c1 * p["w"])

    if cls == "quantiser":
        q_rnd, q_out, q_ex = uc["quantiser"]["coeffs"]
        in_w, in_f, out_w, out_f = p["in_w"], p["in_f"], p["out_w"], p["out_f"]
        sh = in_f - out_f
        i_in = in_w - in_f - 1
        i_out = out_w - out_f - 1
        w_rnd = max(0, in_w - sh + 1) if sh > 0 else 0
        sat = 1 if (i_in > i_out or (sh > 0 and i_in == i_out)) else 0
        w_ex = max(1, i_in - i_out + 1) if sat else 0
        return cnt * (q_rnd * w_rnd + q_out * out_w + q_ex * (sat * w_ex))

    if cls == "mux":
        k, w = p["k"], p["w"]
        if k == 2:
            return cnt * uc["mux2"]["coeffs"][0] * w
        return cnt * uc["mux_wide"]["coeffs"][0] * (k - 1) * w

    if cls == "ff":
        ff_type = p.get("ff_type", "sdffe")
        key = f"ff_{ff_type}"
        return cnt * uc[key]["coeffs"][0] * p["w"]

    if cls == "storage":
        return cnt * uc["storage"]["coeffs"][0] * p["bits"]

    if cls == "control":
        return 0.0  # populated from per-module control constants

    raise ValueError(f"Unknown device class: {cls}")


def evaluate_structural(
    cfg: dict,
    unit_costs: dict,
    control_consts: dict[str, float] | None = None,
    class_scales: dict[str, float] | None = None,
    include_dead_top_outputs: bool = False,
) -> dict:
    """Evaluate device-level structural area breakdown (total, per module, per class, per node)."""
    ops = build_inventory(cfg, include_dead_top_outputs=include_dead_top_outputs)
    c_consts = control_consts or {}
    c_scales = class_scales or {}

    per_mod = {
        m: {"logic_area": 0.0, "storage_area": 0.0, "inferred_mem_bits": 0, "total_area": 0.0,
            "by_device_class": {cls: 0.0 for cls in DEVICE_CLASSES}}
        for m in MODULES
    }
    by_class = {cls: 0.0 for cls in DEVICE_CLASSES}
    by_node = defaultdict(lambda: {"logic_area": 0.0, "storage_area": 0.0, "total_area": 0.0})

    for op in ops:
        mod = op["module"]
        cls = op["device_class"]
        node = op["node"]
        if cls == "control":
            raw = float(c_consts.get(mod, 0.0))
        else:
            raw = op_unit_area(op, unit_costs)
        scale = float(c_scales.get(cls, 1.0))
        area = raw * scale

        per_mod[mod]["by_device_class"][cls] += area
        by_class[cls] += area
        if cls == "storage":
            bits = op["count"] * op["params"]["bits"]
            per_mod[mod]["inferred_mem_bits"] += bits
            per_mod[mod]["storage_area"] += area
            by_node[node]["storage_area"] += area
        else:
            per_mod[mod]["logic_area"] += area
            by_node[node]["logic_area"] += area
        per_mod[mod]["total_area"] += area
        by_node[node]["total_area"] += area

    total_logic = sum(v["logic_area"] for v in per_mod.values())
    total_storage = sum(v["storage_area"] for v in per_mod.values())
    total_bits = sum(v["inferred_mem_bits"] for v in per_mod.values())

    return {
        "name": cfg.get("name", "custom"),
        "logic_area": round(total_logic, 2),
        "inferred_mem_bits": int(total_bits),
        "storage_area": round(total_storage, 2),
        "total_area": round(total_logic + total_storage, 2),
        "per_module": {
            m: {
                "logic_area": round(v["logic_area"], 2),
                "inferred_mem_bits": int(v["inferred_mem_bits"]),
                "storage_area": round(v["storage_area"], 2),
                "total_area": round(v["total_area"], 2),
                "by_device_class": {k: round(val, 2) for k, val in v["by_device_class"].items()},
            }
            for m, v in per_mod.items()
        },
        "per_device_class": {k: round(v, 2) for k, v in by_class.items()},
        "per_node": {
            k: {
                "logic_area": round(v["logic_area"], 2),
                "storage_area": round(v["storage_area"], 2),
                "total_area": round(v["total_area"], 2),
            }
            for k, v in sorted(by_node.items())
        },
    }


def node_sensitivities(
    cfg: dict,
    unit_costs: dict,
    control_consts: dict[str, float] | None = None,
    class_scales: dict[str, float] | None = None,
) -> dict:
    """Compute per-node area sensitivity (dArea/dW and dArea/dF in um^2/bit) by +1 bit perturbation."""
    base = evaluate_structural(cfg, unit_costs, control_consts, class_scales)
    out = {}
    for node_name, (w, f) in sorted(cfg["nodes"].items()):
        # +1 bit in W (holding F fixed -> +1 integer bit)
        c_w = copy.deepcopy(cfg)
        c_w["nodes"][node_name] = [w + 1, f]
        r_w = evaluate_structural(c_w, unit_costs, control_consts, class_scales)
        # +1 bit in F (holding W fixed -> shifts binary point by 1)
        c_f = copy.deepcopy(cfg)
        c_f["nodes"][node_name] = [w, f + 1]
        r_f = evaluate_structural(c_f, unit_costs, control_consts, class_scales)
        out[node_name] = {
            "dLogic_dW": round(r_w["logic_area"] - base["logic_area"], 2),
            "dStorage_dW": round(r_w["storage_area"] - base["storage_area"], 2),
            "dTotal_dW": round(r_w["total_area"] - base["total_area"], 2),
            "dLogic_dF": round(r_f["logic_area"] - base["logic_area"], 2),
            "dTotal_dF": round(r_f["total_area"] - base["total_area"], 2),
        }
    # Also Viterbi parameters
    for vkey in ["q", "branchWidth", "metricWidth", "depth", "shift"]:
        c_v = copy.deepcopy(cfg)
        cur = int(c_v["vit"].get(vkey) or (192 if vkey == "depth" else 0))
        if vkey == "depth" and cur >= 192:
            # Perturb -1 for depth at 192 cap
            c_v["vit"][vkey] = cur - 1
            r_v = evaluate_structural(c_v, unit_costs, control_consts, class_scales)
            sign = -1.0
        else:
            c_v["vit"][vkey] = cur + 1
            r_v = evaluate_structural(c_v, unit_costs, control_consts, class_scales)
            sign = 1.0
        out[f"vit.{vkey}"] = {
            "dLogic_dParam": round(sign * (r_v["logic_area"] - base["logic_area"]), 2),
            "dStorage_dParam": round(sign * (r_v["storage_area"] - base["storage_area"]), 2),
            "dTotal_dParam": round(sign * (r_v["total_area"] - base["total_area"]), 2),
        }
    return out


def dump_yosys_pretechmap(module: str, cfg: dict) -> dict:
    """Run Yosys up to pre-techmap (memory -nomap; opt_clean) and extract cell counts/widths."""
    with tempfile.TemporaryDirectory(prefix=f"xchk_{module}_") as td:
        work = Path(td)
        (work / "link_width_pkg.svh").write_text(generate_svh(cfg))
        (work / "fx_primitives.sv").write_text(
            re.sub(r"\balways_comb\b", "always @*", (RTL_DIR / "fx_primitives.sv").read_text())
        )
        sv_paths = []
        for fname in MODULE_FILES[module]:
            if fname == "fx_primitives.sv":
                sv_paths.append(work / "fx_primitives.sv")
                continue
            dst = work / fname
            dst.write_text(re.sub(r"\balways_comb\b", "always @*", (RTL_DIR / fname).read_text()))
            sv_paths.append(dst)
        read_cmds = "\n".join(f'read_verilog -sv -I"{work}" "{p}"' for p in sv_paths)
        net_json = work / "net.json"
        ys = f"""{read_cmds}
hierarchy -check -top {module}
proc
flatten
opt
wreduce
memory -nomap
opt_clean
write_json "{net_json}"
"""
        (work / "run.ys").write_text(ys)
        subprocess.run(["yosys", "-Q", "-s", str(work / "run.ys")], check=True,
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        cells = json.loads(net_json.read_text())["modules"][module]["cells"]

    stats = {
        "mul_real": [],       # (A_WIDTH, B_WIDTH) excluding 1-bit index multiplies
        "mul_idx_1bit": 0,
        "add_sub_neg_bits": 0,
        "cmp_bits": 0,
        "mux_eq2_bits": 0,
        "dff_bits": 0,
        "mem_bits": 0,
    }
    for c in cells.values():
        ct = c["type"]
        p = _parse_params(c)
        if ct == "$mul":
            aw, bw = p.get("A_WIDTH", 0), p.get("B_WIDTH", 0)
            if min(aw, bw) <= 1:
                stats["mul_idx_1bit"] += 1
            else:
                stats["mul_real"].append((max(aw, bw), min(aw, bw)))
        elif ct in {"$add", "$sub", "$neg"}:
            stats["add_sub_neg_bits"] += p.get("Y_WIDTH", 0)
        elif ct in {"$lt", "$le", "$gt", "$ge"}:
            stats["cmp_bits"] += max(p.get("A_WIDTH", 0), p.get("B_WIDTH", 0))
        elif ct == "$mux":
            stats["mux_eq2_bits"] += p.get("WIDTH", 0)
        elif ct == "$pmux":
            stats["mux_eq2_bits"] += p.get("WIDTH", 0) * p.get("S_WIDTH", 1)
        elif "dff" in ct:
            stats["dff_bits"] += p.get("WIDTH", 0)
        elif ct == "$mem_v2":
            stats["mem_bits"] += p.get("SIZE", 0) * p.get("WIDTH", 0)
    stats["mul_real"].sort(reverse=True)
    return stats


def crosscheck_tables(table_paths: list[Path]) -> dict:
    """Cross-check inventory vs Yosys pre-techmap stats across tables and modules."""
    report = {}
    for tp in table_paths:
        cfg = json.loads(tp.read_text())
        name = cfg["name"]
        inv_standalone = build_inventory(cfg, include_dead_top_outputs=True)
        inv_top = build_inventory(cfg, include_dead_top_outputs=False)
        mod_res = {}
        for mod in [m for m in MODULES if m != "rx_top_control"] + ["rx_top"]:
            ys = dump_yosys_pretechmap(mod, cfg)
            ops = inv_top if mod == "rx_top" else [o for o in inv_standalone if o["module"] == mod]
            inv_muls = []
            inv_mem = 0
            inv_dff_dp = 0
            for o in ops:
                cls = o["device_class"]
                p = o["params"]
                if cls == "multiplier":
                    for _ in range(o["count"]):
                        inv_muls.append((max(p["wa"], p["wb"]), min(p["wa"], p["wb"])))
                elif cls == "squarer":
                    for _ in range(o["count"]):
                        inv_muls.append((p["w"], p["w"]))
                elif cls == "const_mul":
                    for _ in range(o["count"]):
                        inv_muls.append((max(p["wa"], p["wc_eff"]), min(p["wa"], p["wc_eff"])))
                elif cls == "storage":
                    inv_mem += o["count"] * p["bits"]
                elif cls == "ff":
                    inv_dff_dp += o["count"] * p["w"]
            inv_muls.sort(reverse=True)
            mod_res[mod] = {
                "yosys_mul_count": len(ys["mul_real"]),
                "inv_mul_count": len(inv_muls),
                "yosys_mul_idx_1bit": ys["mul_idx_1bit"],
                "yosys_muls": ys["mul_real"],
                "inv_muls_eff": inv_muls,
                "yosys_mem_bits": ys["mem_bits"],
                "inv_mem_bits": inv_mem,
                "mem_diff_bits": inv_mem - ys["mem_bits"],
                "yosys_dff_bits": ys["dff_bits"],
                "inv_dff_datapath_bits": inv_dff_dp,
                "dff_control_and_wreduce_diff": ys["dff_bits"] - inv_dff_dp,
                "yosys_add_sub_neg_bits": ys["add_sub_neg_bits"],
                "yosys_cmp_bits": ys["cmp_bits"],
                "yosys_mux_eq2_bits": ys["mux_eq2_bits"],
            }
        report[name] = mod_res
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--crosscheck", action="store_true")
    args = parser.parse_args()

    if args.crosscheck:
        tables = [
            WIDTHS_DIR / "wide_f1.json",
            WIDTHS_DIR / "random/rand_01.json",
            WIDTHS_DIR / "random/rand_07.json",
            WIDTHS_DIR / "random/rand_15.json",
        ]
        rep = crosscheck_tables(tables)
        out_path = ROOT / "results/link-rtl/cost/yosys_crosscheck.json"
        out_path.parent.mkdir(parents=True, exist_ok=True)
        out_path.write_text(json.dumps(rep, indent=2) + "\n")
        for tname, mods in rep.items():
            print(f"\n=== Cross-Check: {tname} ===")
            print(f"  {'Module':<14s} | {'Mul Y/I (+1b)':<14s} | {'Mem Y/I (diff)':<18s} | {'DFF Y / DP (ctrl)':<20s}")
            for m, d in mods.items():
                print(
                    f"  {m:<14s} | {d['yosys_mul_count']:2d}/{d['inv_mul_count']:2d} (+{d['yosys_mul_idx_1bit']})    "
                    f"| {d['yosys_mem_bits']:6d}/{d['inv_mem_bits']:6d} ({d['mem_diff_bits']:+d}) "
                    f"| {d['yosys_dff_bits']:4d} / {d['inv_dff_datapath_bits']:4d} ({d['dff_control_and_wreduce_diff']:+d})"
                )
        print(f"\nSaved {out_path}")


if __name__ == "__main__":
    main()
