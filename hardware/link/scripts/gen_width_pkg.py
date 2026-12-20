#!/usr/bin/env python3
"""Generate SystemVerilog width & constant header from a single-source JSON width table.

Matches MATLAB fx_quant (round-half-to-+inf, saturate) bit-exactly for all derived
constants: 48-tap IS-95 MF coefficients, AGC thresholds, pilot/traffic scale factors.
"""
import argparse
import json
import math
from pathlib import Path

# IS-2000-2-A Table 2.1.3.1.13.1-1 half-filter (identical to init_syncrake.m)
IS95_HALF_TAPS = [
    -0.025288315, -0.034167931, -0.035752323, -0.016733702,
     0.021602514,  0.064938487,  0.091002137,  0.081894974,
     0.037071157, -0.021998074, -0.060716277, -0.051178658,
     0.007874526,  0.084368728,  0.126869306,  0.094528345,
    -0.012839661, -0.143477028, -0.211829088, -0.140513128,
     0.094601918,  0.441387140,  0.785875640,  1.0,
]

# IS-98 amplitudes (identical to link_config.m)
PILOT_AMP = 10.0 ** (8.6 / 20.0)
TRAFFIC_AMP = 1.0

NODE_MACRO_MAP = {
    "adc.out":           "ADC_OUT",
    "agc.detector":      "AGC_DET",
    "agc.sq":            "AGC_SQ",
    "agc.acc":           "AGC_ACC",
    "agc.threshLo":      "AGC_TH",
    "mf.input":          "MF_IN",
    "mf.coef":           "MF_COEF",
    "mf.product":        "MF_PROD",
    "mf.acc":            "MF_ACC",
    "mf.out":            "MF_OUT",
    "search.input":      "SRCH_IN",
    "search.despread":   "SRCH_DES",
    "search.cohAcc":     "SRCH_COH",
    "search.cohScaled":  "SRCH_SCL",
    "search.sq":         "SRCH_SQ",
    "search.instEnergy": "SRCH_INST",
    "search.iirDiff":    "SRCH_DIFF",
    "search.iirStep":    "SRCH_STEP",
    "search.avgEnergy":  "SRCH_AVG",
    "search.floorSum":   "SRCH_FLR",
    "finger.input":      "FNG_IN",
    "finger.despread":   "FNG_DES",
    "pilot.acc":         "PIL_ACC",
    "pilot.shift":       "PIL_SH",
    "pilot.scaleCoef":   "PIL_COEF",
    "pilot.sym":         "PIL_SYM",
    "pilot.maAcc":       "PIL_MA",
    "pilot.hHat":        "PIL_HHAT",
    "rake.acc":          "RK_ACC",
    "rake.shift":        "RK_SH",
    "rake.scaleCoef":    "RK_COEF",
    "rake.sym":          "RK_SYM",
    "rake.weighted":     "RK_WGT",
    "rake.mrc":          "RK_MRC",
    "rake.repAcc":       "RK_REP",
    "rake.soft":         "RK_SOFT",
}


def fx_quant_signed_int(val: float, W: int, F: int) -> int:
    """Bit-exact equivalent of MATLAB fx_quant(val, fx_fmt(W, F)) integer q."""
    scaled = math.ldexp(val, F)
    q = math.floor(scaled)
    if (scaled - q) >= 0.5:
        q += 1
    lo = -(1 << (W - 1))
    hi = (1 << (W - 1)) - 1
    if q < lo:
        q = lo
    elif q > hi:
        q = hi
    return int(q)


def sv_signed_lit(val: int, W: int) -> str:
    """Format a signed W-bit integer as a valid SystemVerilog literal."""
    if val < 0:
        return f"-{W}'sd{abs(val)}"
    return f"{W}'sd{val}"


def compute_is95_taps() -> list[float]:
    h = IS95_HALF_TAPS + list(reversed(IS95_HALF_TAPS))
    norm_h = math.sqrt(sum(x * x for x in h))
    return [x / norm_h for x in h]


def receiver_options(cfg: dict, block: int) -> tuple[int, list[str]]:
    defaults = dict(agcSegmentSamples=0, searchCoherentChips=1024, searchSegments=24,
                    fingerRoundEven=False, lowRateFiveEighths=False, lowRateDepth=0)
    options = cfg.get("receiver", {})
    if not isinstance(options, dict):
        raise ValueError("receiver must be an object")
    for key, value in options.items():
        if key not in defaults or type(value) is not type(defaults[key]):
            raise ValueError(f"Invalid receiver option {key}={value!r}")
    opts = defaults | options
    defines = []
    segment = opts["agcSegmentSamples"]
    if segment:
        if (segment < 2 or segment & (segment-1) or block <= 0 or block % segment or
                block & (block-1) or 98304 % block):
            raise ValueError("AGC segment must divide the block and both must be powers of two")
        defines.append(f"`define AGC_SEG_LOG2 {segment.bit_length()-1}")
    nc, count = opts["searchCoherentChips"], opts["searchSegments"]
    if nc < 64 or nc & (nc-1) or count < 1 or nc * count > 24576:
        raise ValueError("Invalid coherent length or sweep duration")
    if (nc, count) != (1024, 24):
        defines.extend([f"`define SEARCH_COH_LOG2 {nc.bit_length()-1}",
                        f"`define SEARCH_SEGMENTS {count}"])
    if opts["fingerRoundEven"]:
        defines.append("`define FINGER_ROUND_EVEN")
    if opts["lowRateFiveEighths"]:
        nodes = cfg["nodes"]
        if nodes["rake.repAcc"] not in ([8, 9], [8, 10]) or nodes["rake.soft"] != [5, 9]:
            raise ValueError("5/8 scaling requires repAcc [8,9/10] and soft [5,9]")
        defines.append("`define LOW_RATE_FIVE_EIGHTHS")
    depth = opts["lowRateDepth"]
    if depth:
        vit = cfg["vit"]
        if not (1 <= depth <= 45 and type(vit.get("depth")) is int and 1 <= vit["depth"] <= 40 and
                vit["q"] == 4 and vit["metricWidth"] <= 7):
            raise ValueError("Low-rate traceback requires the unified SRAM layout (40/45 rows)")
        defines.append(f"`define VIT_LR_DEPTH {depth}")
    return block // (segment or 1), defines


def generate_svh(cfg: dict) -> str:
    nodes = cfg["nodes"]
    agc = cfg.get("agc", {})
    vit = cfg["vit"]

    target_power = float(agc.get("targetPower", 1.0))
    step_db = float(agc.get("stepDb", 0.5))
    block_samples = int(agc.get("blockSamples", 1024))
    min_gain_db = float(agc.get("minGainDb", -24.0))
    max_gain_db = float(agc.get("maxGainDb", 24.0))
    min_idx = round(min_gain_db / step_db)
    max_idx = round(max_gain_db / step_db)

    # Verify threshold binary point matches agc.acc
    w_acc, f_acc = nodes["agc.acc"]
    w_thl, f_thl = nodes["agc.threshLo"]
    w_thh, f_thh = nodes["agc.threshHi"]
    assert f_thl == f_acc and f_thh == f_acc, "agc.threshLo/Hi must share F with agc.acc"

    terms, defines = receiver_options(cfg, block_samples)
    t_lo_real = terms * target_power * (10.0 ** (-step_db / 20.0))
    t_hi_real = terms * target_power * (10.0 ** (+step_db / 20.0))
    t_lo_q = fx_quant_signed_int(t_lo_real, w_thl, f_thl)
    t_hi_q = fx_quant_signed_int(t_hi_real, w_thh, f_thh)

    w_mf_coef, f_mf_coef = nodes["mf.coef"]
    mf_taps = compute_is95_taps()
    mf_taps_q = [fx_quant_signed_int(t, w_mf_coef, f_mf_coef) for t in mf_taps]

    inv_sqrt2 = 1.0 / math.sqrt(2.0)
    w_pil_c, f_pil_c = nodes["pilot.scaleCoef"]
    pil_coef_q = fx_quant_signed_int(inv_sqrt2 / PILOT_AMP, w_pil_c, f_pil_c)

    w_rk_c, f_rk_c = nodes["rake.scaleCoef"]
    rk_coef_r1_q = fx_quant_signed_int(inv_sqrt2 / (TRAFFIC_AMP / math.sqrt(1.0)), w_rk_c, f_rk_c)
    rk_coef_r2_q = fx_quant_signed_int(inv_sqrt2 / (TRAFFIC_AMP / math.sqrt(2.0)), w_rk_c, f_rk_c)
    rk_coef_r4_q = fx_quant_signed_int(inv_sqrt2 / (TRAFFIC_AMP / math.sqrt(4.0)), w_rk_c, f_rk_c)

    lines = [
        "// Auto-generated by hardware/link/scripts/gen_width_pkg.py",
        f"// Source width table: {cfg.get('name', 'unnamed')}",
        "`ifndef LINK_WIDTH_PKG_SVH",
        "`define LINK_WIDTH_PKG_SVH",
        "",
        "// Per-node word length (W) and fractional length (F)",
    ]
    lines.extend(defines)
    for node_name, macro in NODE_MACRO_MAP.items():
        w, f = nodes[node_name]
        lines.append(f"`define W_{macro:<10s} {int(w)}")
        lines.append(f"`define F_{macro:<10s} {int(f)}")

    # Separate threshLo / threshHi widths if they ever differ
    lines.append(f"`define W_AGC_TH_LO  {int(w_thl)}")
    lines.append(f"`define W_AGC_TH_HI  {int(w_thh)}")
    lines.append("")
    lines.append("// AGC derived constants")
    lines.append(f"`define AGC_BLOCK_SAMPLES {block_samples}")
    lines.append(f"`define AGC_MIN_IDX       {min_idx}")
    lines.append(f"`define AGC_MAX_IDX       {max_idx}")
    lines.append(f"`define AGC_THRESH_LO_Q   {sv_signed_lit(t_lo_q, w_thl)}")
    lines.append(f"`define AGC_THRESH_HI_Q   {sv_signed_lit(t_hi_q, w_thh)}")
    lines.append("")
    lines.append("// Finger scaling constants (1 / (A * sqrt(2)))")
    lines.append(f"`define PILOT_SCALE_Q     {sv_signed_lit(pil_coef_q, w_pil_c)}")
    lines.append(f"`define RAKE_SCALE_R1_Q   {sv_signed_lit(rk_coef_r1_q, w_rk_c)}")
    lines.append(f"`define RAKE_SCALE_R2_Q   {sv_signed_lit(rk_coef_r2_q, w_rk_c)}")
    lines.append(f"`define RAKE_SCALE_R4_Q   {sv_signed_lit(rk_coef_r4_q, w_rk_c)}")
    lines.append("")
    lines.append("// Viterbi parameters")
    lines.append(f"`define VIT_Q             {int(vit['q'])}")
    lines.append(f"`define VIT_SHIFT         {int(vit['shift'])}")
    lines.append(f"`define VIT_BW            {int(vit['branchWidth'])}")
    lines.append(f"`define VIT_MW            {int(vit['metricWidth'])}")
    depth = vit.get("depth")
    if depth is None:
        depth = 192
    lines.append(f"`define VIT_TB_DEPTH      {int(depth)}")
    lines.append("")
    lines.append("// 48-tap IS-95 matched filter coefficients")
    for idx, q in enumerate(mf_taps_q):
        lines.append(f"`define MF_COEF_{idx:02d}       {sv_signed_lit(q, w_mf_coef)}")
    lines.append("")
    lines.append("`endif // LINK_WIDTH_PKG_SVH")
    lines.append("")
    return "\n".join(lines)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("width_json", type=Path, help="Input width table JSON")
    parser.add_argument("-o", "--output", type=Path, required=True, help="Output .svh path")
    args = parser.parse_args()

    cfg = json.loads(args.width_json.read_text())
    svh = generate_svh(cfg)
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(svh)


if __name__ == "__main__":
    main()
