#!/usr/bin/env python3
"""Calibrate standalone sky130 unit-area functions for every hardware device class (Rev 3).

Synthesizes standalone SystemVerilog primitives through the exact same Yosys + sky130
flow used for receiver modules, and fits non-negative physically interpretable unit-area
models via active-set non-negative least squares (NNLS).

Outputs:
  hardware/link/cost/primitive_unit_costs.json
  results/link-rtl/cost/primitive_sweeps.json
"""
import argparse
from concurrent.futures import ThreadPoolExecutor, as_completed
import json
import math
from pathlib import Path
import re
import subprocess
import sys
import tempfile

import numpy as np

COST_DIR = Path(__file__).resolve().parent
ROOT = COST_DIR.parents[2]
RTL_DIR = ROOT / "hardware/link/rtl"
SCRIPTS_DIR = ROOT / "hardware/link/scripts"
RESULTS_DIR = ROOT / "results/link-rtl/cost"
SKY130_LIB = Path("/usr/local/share/yosys/liberty/sky130_fd_sc_hd/sky130_fd_sc_hd__tt_025C_1v80.lib")

sys.path.insert(0, str(SCRIPTS_DIR))
from gen_width_pkg import compute_is95_taps, fx_quant_signed_int, PILOT_AMP, TRAFFIC_AMP  # noqa: E402


def nnls(A: np.ndarray, b: np.ndarray) -> np.ndarray:
    """Lawson-Hanson active-set non-negative least squares: min ||Ax - b||_2 s.t. x >= 0."""
    m, n = A.shape
    x = np.zeros(n, dtype=float)
    passive = np.zeros(n, dtype=bool)
    tol = 1e-10 * max(1.0, float(np.linalg.norm(A, 1)))
    for _ in range(10 * n):
        w = A.T @ (b - A @ x)
        active_idx = np.where(~passive)[0]
        if active_idx.size == 0 or np.max(w[active_idx]) <= tol:
            break
        t = active_idx[int(np.argmax(w[active_idx]))]
        passive[t] = True
        while True:
            p_idx = np.where(passive)[0]
            Ap = A[:, p_idx]
            sp, _, _, _ = np.linalg.lstsq(Ap, b, rcond=None)
            s = np.zeros(n, dtype=float)
            s[p_idx] = sp
            if np.all(s[p_idx] > 0.0):
                x = s
                break
            neg = p_idx[s[p_idx] <= 0.0]
            alpha = float(np.min(x[neg] / (x[neg] - s[neg])))
            x = x + alpha * (s - x)
            x[np.abs(x) < 1e-12] = 0.0
            passive[x <= 0.0] = False
    return np.maximum(x, 0.0)


def csd_nonzero_digits(val: int) -> int:
    """Count non-zero digits in Canonical Signed Digit (CSD) representation of integer."""
    n = abs(int(val))
    count = 0
    while n > 0:
        if n & 1:
            count += 1
            if n & 2:
                n += 1  # -1 digit with carry
            else:
                n -= 1  # +1 digit
        n >>= 1
    return count


def synth_sv(top: str, sv_code: str, include_fx: bool = False) -> float:
    """Synthesize standalone SV snippet with Yosys + sky130 and return mapped area (um^2)."""
    with tempfile.TemporaryDirectory(prefix=f"prim_{top}_") as td:
        work = Path(td)
        sv_files = []
        if include_fx:
            fx_dst = work / "fx_primitives.sv"
            fx_dst.write_text(re.sub(r"\balways_comb\b", "always @*", (RTL_DIR / "fx_primitives.sv").read_text()))
            sv_files.append(fx_dst)
        src = work / f"{top}.sv"
        src.write_text(sv_code)
        sv_files.append(src)

        read_cmds = "\n".join(f'read_verilog -sv -I"{work}" "{p}"' for p in sv_files)
        ys = f"""{read_cmds}
hierarchy -check -top {top}
proc
flatten
opt
wreduce
techmap
opt
dfflibmap -liberty "{SKY130_LIB}"
abc -fast -liberty "{SKY130_LIB}"
opt_clean
stat -liberty "{SKY130_LIB}"
"""
        ys_path = work / "synth.ys"
        ys_path.write_text(ys)
        proc = subprocess.run(["yosys", "-s", str(ys_path)], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        if proc.returncode != 0:
            raise RuntimeError(f"Yosys failed for {top}:\n" + "\n".join(proc.stdout.splitlines()[-20:]))
        matches = re.findall(r"Chip area for module [^:]+:\s*([\d.]+)", proc.stdout)
        return float(matches[-1]) if matches else 0.0


def build_sweep_tasks() -> list[tuple[str, dict, str, bool]]:
    tasks = []

    # 1. Adder (signed W-bit)
    for w in [6, 10, 14, 18, 24, 32, 40, 50, 60, 72, 80]:
        sv = f"""module prim_add(input logic signed [{w-1}:0] a, b, output logic signed [{w}:0] y);
  assign y = a + b;
endmodule"""
        tasks.append(("adder", {"w": w}, sv, False))

    # 1b. Subtractor & Negator check
    for w in [16, 38, 50]:
        sv_sub = f"""module prim_sub(input logic signed [{w-1}:0] a, b, output logic signed [{w}:0] y);
  assign y = a - b;
endmodule"""
        tasks.append(("subtractor_check", {"w": w}, sv_sub, False))
        sv_neg = f"""module prim_neg(input logic signed [{w-1}:0] a, output logic signed [{w}:0] y);
  assign y = -$signed({{a[{w-1}], a}});
endmodule"""
        tasks.append(("negator_check", {"w": w}, sv_neg, False))

    # 2. General signed multiplier (Wa x Wb)
    for wa in [8, 12, 18, 24, 32, 38, 50]:
        for wb in [6, 8, 12, 18, 25, 38]:
            if wb > wa:
                continue
            sv = f"""module prim_mul(input logic signed [{wa-1}:0] a, input logic signed [{wb-1}:0] b, output logic signed [{wa+wb-1}:0] y);
  assign y = $signed(a) * $signed(b);
endmodule"""
            tasks.append(("multiplier", {"wa": wa, "wb": wb}, sv, False))

    # 3. Signed squarer (W x W, same operand)
    for w in [6, 10, 14, 18, 24, 30, 38, 44]:
        sv = f"""module prim_sq(input logic signed [{w-1}:0] a, output logic signed [{2*w-1}:0] y);
  assign y = $signed(a) * $signed(a);
endmodule"""
        tasks.append(("squarer", {"w": w}, sv, False))

    # 4a. Single fixed-constant multiplier (sweep Wa and CSD nonzero digits N_nz)
    # Construct deterministic positive constants with exact CSD digit counts
    const_samples = [
        (2, 0b101),               # 2 CSD digits
        (3, 0b10101),             # 3 CSD digits
        (4, 0b1010101),           # 4 CSD digits
        (6, 0b10101010101),       # 6 CSD digits
        (8, 0b101010101010101),   # 8 CSD digits
        (10, 0b1010101010101010101), # 10 CSD digits
    ]
    for wa in [12, 20, 28, 38]:
        for nnz, cval in const_samples:
            cw = cval.bit_length() + 1
            sv = f"""module prim_cmul(input logic signed [{wa-1}:0] a, output logic signed [{wa+cw-1}:0] y);
  localparam logic signed [{cw-1}:0] C = {cw}'sd{cval};
  assign y = $signed(a) * C;
endmodule"""
            tasks.append(("const_mul_single", {"wa": wa, "cw": cw, "nnz": csd_nonzero_digits(cval)}, sv, False))

    # 4b. Multiplexed constant-table multiplier (exact RTL pattern: 16-tap IS-95 MF lane & 4-const Finger scale)
    is95_taps = compute_is95_taps()
    for wa in [10, 16, 24, 32, 38]:
        for wc, fc in [(8, 6), (12, 10), (16, 14), (20, 18), (25, 23)]:
            taps_q = [fx_quant_signed_int(is95_taps[3 * g], wc, fc) for g in range(16)]
            avg_nnz = sum(csd_nonzero_digits(v) for v in taps_q) / 16.0
            cases = "\n".join(
                f"      4'd{g}: c = {'-' if v < 0 else ''}{wc}'sd{abs(v)};"
                for g, v in enumerate(taps_q)
            )
            sv = f"""module prim_cmul16(input logic signed [{wa-1}:0] a, input logic [3:0] sel, output logic signed [{wa+wc-1}:0] y);
  logic signed [{wc-1}:0] c;
  always @* begin
    case (sel)
{cases}
      default: c = '0;
    endcase
  end
  assign y = $signed(a) * c;
endmodule"""
            tasks.append(("const_mul_mux16", {"wa": wa, "wc": wc, "wc_eff": 1 + fc, "avg_nnz": avg_nnz}, sv, False))

    inv_s2 = 1.0 / math.sqrt(2.0)
    for wa in [12, 20, 28, 38]:
        for wc, fc in [(8, 6), (14, 12), (20, 18), (25, 23)]:
            cvals = [
                fx_quant_signed_int(inv_s2 / PILOT_AMP, wc, fc),
                fx_quant_signed_int(inv_s2 / (TRAFFIC_AMP / 1.0), wc, fc),
                fx_quant_signed_int(inv_s2 / (TRAFFIC_AMP / math.sqrt(2.0)), wc, fc),
                fx_quant_signed_int(inv_s2 / (TRAFFIC_AMP / 2.0), wc, fc),
            ]
            avg_nnz = sum(csd_nonzero_digits(v) for v in cvals) / 4.0
            cases = "\n".join(
                f"      2'd{i}: c = {'-' if v < 0 else ''}{wc}'sd{abs(v)};"
                for i, v in enumerate(cvals)
            )
            sv = f"""module prim_cmul4(input logic signed [{wa-1}:0] a, input logic [1:0] sel, output logic signed [{wa+wc-1}:0] y);
  logic signed [{wc-1}:0] c;
  always @* begin
    case (sel)
{cases}
      default: c = '0;
    endcase
  end
  assign y = $signed(a) * c;
endmodule"""
            tasks.append(("const_mul_mux4", {"wa": wa, "wc": wc, "wc_eff": 2 + fc, "avg_nnz": avg_nnz}, sv, False))

    # 5. Comparator (signed <)
    for w in [8, 14, 20, 28, 38, 50, 64]:
        sv = f"""module prim_cmp(input logic signed [{w-1}:0] a, b, output logic y);
  assign y = (a < b);
endmodule"""
        tasks.append(("comparator", {"w": w}, sv, False))

    # 6. Quantiser (fx_quant_s across all 4 regimes: SH<=0/SH>0 x sat/no-sat)
    quant_cases = [
        # (in_w, in_f, out_w, out_f)
        # SH = 0, no-sat (pure wire)
        (24, 12, 24, 12),
        (24, 12, 32, 12),
        # SH = 0, sat only (I_in > I_out)
        (38, 22, 30, 22),
        (50, 22, 38, 22),
        (40, 16, 20, 16),
        (54, 45, 53, 45),
        # SH > 0, no-sat (I_in < I_out)
        (38, 22, 38, 18),
        (50, 22, 46, 16),
        (40, 26, 36, 16),
        # SH > 0, sat (I_in >= I_out)
        (50, 22, 38, 16),
        (63, 45, 53, 45),
        (77, 36, 50, 22),
        (77, 44, 38, 22),
        (53, 45, 38, 22),
        (50, 32, 38, 22),
        (38, 22, 18, 10),
        (28, 16, 14, 8),
        (20, 12, 10, 6),
        # SH < 0, sat (left shift + sat)
        (38, 18, 38, 22),
        (24, 10, 24, 14),
    ]
    for in_w, in_f, out_w, out_f in quant_cases:
        sh = in_f - out_f
        i_in = in_w - in_f - 1
        i_out = out_w - out_f - 1
        w_rnd = max(0, in_w - sh + 1) if sh > 0 else 0
        sat = 1 if (i_in > i_out or (sh > 0 and i_in == i_out)) else 0
        w_ex = max(1, i_in - i_out + 1) if sat else 0
        sv = f"""module prim_quant(input logic signed [{in_w-1}:0] a, output logic signed [{out_w-1}:0] y);
  fx_quant_s #({in_w}, {in_f}, {out_w}, {out_f}) u_q (.in_val(a), .out_val(y));
endmodule"""
        tasks.append((
            "quantiser",
            {"in_w": in_w, "in_f": in_f, "out_w": out_w, "out_f": out_f,
             "sh": sh, "w_rnd": w_rnd, "sat": sat, "w_ex": w_ex},
            sv, True,
        ))

    # 7. Multiplexer (K:1 mux of width W)
    for k in [2, 4, 8, 16]:
        sel_w = int(math.log2(k))
        for w in [8, 16, 24, 38, 50]:
            if k == 16 and w == 50:
                continue
            ports = ", ".join(f"input logic [{w-1}:0] d{i}" for i in range(k))
            cases = "\n".join(f"      {sel_w}'d{i}: y = d{i};" for i in range(k))
            sv = f"""module prim_mux({ports}, input logic [{sel_w-1}:0] sel, output logic [{w-1}:0] y);
  always @* begin
    case (sel)
{cases}
      default: y = '0;
    endcase
  end
endmodule"""
            tasks.append(("mux", {"k": k, "w": w, "eq2_bits": (k - 1) * w}, sv, False))

    # 8. Flip-flop register (sdffe and dffe)
    for w in [8, 16, 32, 64, 128]:
        sv_sdffe = f"""module prim_sdffe(input logic clk, rst, en, input logic [{w-1}:0] d, output logic [{w-1}:0] q);
  always_ff @(posedge clk) begin
    if (rst) q <= '0;
    else if (en) q <= d;
  end
endmodule"""
        tasks.append(("ff_sdffe", {"w": w}, sv_sdffe, False))
        sv_dffe = f"""module prim_dffe(input logic clk, en, input logic [{w-1}:0] d, output logic [{w-1}:0] q);
  always_ff @(posedge clk) begin
    if (en) q <= d;
  end
endmodule"""
        tasks.append(("ff_dffe", {"w": w}, sv_dffe, False))
        sv_dff = f"""module prim_dff(input logic clk, input logic [{w-1}:0] d, output logic [{w-1}:0] q);
  always_ff @(posedge clk) q <= d;
endmodule"""
        tasks.append(("ff_dff", {"w": w}, sv_dff, False))

    return tasks


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--jobs", type=int, default=12)
    parser.add_argument("--refit-only", action="store_true")
    args = parser.parse_args()

    RESULTS_DIR.mkdir(parents=True, exist_ok=True)
    sweep_path = RESULTS_DIR / "primitive_sweeps.json"
    if args.refit_only and sweep_path.exists():
        raw = json.loads(sweep_path.read_text())
    else:
        tasks = build_sweep_tasks()
        print(f"Running {len(tasks)} standalone primitive syntheses (jobs={args.jobs})...", flush=True)
        raw = {}
        with ThreadPoolExecutor(max_workers=args.jobs) as pool:
            futs = {}
            for idx, (cls, meta, sv, inc_fx) in enumerate(tasks):
                top = re.search(r"module\s+(\w+)", sv).group(1)
                futs[pool.submit(synth_sv, top, sv, inc_fx)] = (cls, meta)
            for fut in as_completed(futs):
                cls, meta = futs[fut]
                area = fut.result()
                raw.setdefault(cls, []).append({**meta, "area": round(area, 4)})

        for cls in raw:
            raw[cls].sort(key=lambda d: tuple(d[k] for k in sorted(d) if k != "area"))

        sweep_path.write_text(json.dumps(raw, indent=2) + "\n")

    # Fit non-negative unit-area functions for each device class
    unit_costs = {}

    def fit_report(name: str, X: np.ndarray, y: np.ndarray, feat_names: list[str]) -> dict:
        c = nnls(X, y)
        yhat = X @ c
        mask = y > 1.0
        rel = np.abs(yhat[mask] - y[mask]) / y[mask] * 100.0 if np.any(mask) else np.array([0.0])
        mae = float(np.mean(np.abs(yhat - y)))
        print(
            f"  {name:<18s}: "
            + ", ".join(f"{fn}={val:.4f}" for fn, val in zip(feat_names, c))
            + f" | mean_err={float(np.mean(rel)):5.2f}%, max_err={float(np.max(rel)):5.2f}%, MAE={mae:.1f} um^2"
        )
        return {
            "features": feat_names,
            "coeffs": [round(float(v), 6) for v in c],
            "n_points": int(len(y)),
            "mean_rel_err_pct": round(float(np.mean(rel)), 3),
            "max_rel_err_pct": round(float(np.max(rel)), 3),
            "mae_um2": round(mae, 2),
        }

    print("\n=== Standalone Sky130 Primitive Unit-Cost Fits (NNLS, all coeffs >= 0) ===")

    # 1. Adder: a0 + a1 * W
    pts = raw["adder"]
    X = np.array([[1.0, p["w"]] for p in pts])
    y = np.array([p["area"] for p in pts])
    unit_costs["adder"] = fit_report("adder", X, y, ["const", "W"])

    # Check subtractor & negator ratios
    sub_ratio = np.mean([p["area"] / (unit_costs["adder"]["coeffs"][0] + unit_costs["adder"]["coeffs"][1] * p["w"]) for p in raw["subtractor_check"]])
    neg_ratio = np.mean([p["area"] / (unit_costs["adder"]["coeffs"][0] + unit_costs["adder"]["coeffs"][1] * p["w"]) for p in raw["negator_check"]])
    print(f"    (check: sub/add ratio = {sub_ratio:.3f}, neg/add ratio = {neg_ratio:.3f})")
    unit_costs["negator_to_adder_ratio"] = round(float(neg_ratio), 4)

    # 2. General multiplier: m0 + m1 * Wa * Wb + m2 * (Wa + Wb)
    pts = raw["multiplier"]
    X = np.array([[1.0, p["wa"] * p["wb"], p["wa"] + p["wb"]] for p in pts])
    y = np.array([p["area"] for p in pts])
    unit_costs["multiplier"] = fit_report("multiplier", X, y, ["const", "Wa*Wb", "Wa+Wb"])

    # 3. Squarer: s0 + s1 * W^2 + s2 * W
    pts = raw["squarer"]
    X = np.array([[1.0, p["w"] ** 2, p["w"]] for p in pts])
    y = np.array([p["area"] for p in pts])
    unit_costs["squarer"] = fit_report("squarer", X, y, ["const", "W^2", "W"])

    # 4a. Single-constant multiplier: k0 + k1 * Wa * (N_nz - 1) + k2 * Wa
    pts = raw["const_mul_single"]
    X = np.array([[1.0, p["wa"] * max(0, p["nnz"] - 1), p["wa"]] for p in pts])
    y = np.array([p["area"] for p in pts])
    unit_costs["const_mul_single"] = fit_report("const_mul_single", X, y, ["const", "Wa*(Nnz-1)", "Wa"])

    # 4b. 16-tap muxed constant multiplier (MF): c0 + c1 * Wa * Wc_eff + c2 * Wa + c3 * Wc_eff
    pts = raw["const_mul_mux16"]
    X = np.array([[1.0, p["wa"] * p["wc_eff"], p["wa"], p["wc_eff"]] for p in pts])
    y = np.array([p["area"] for p in pts])
    unit_costs["const_mul_mux16"] = fit_report("const_mul_mux16", X, y, ["const", "Wa*Wc_eff", "Wa", "Wc_eff"])

    # 4c. 4-tap muxed constant multiplier (Fingers): c0 + c1 * Wa * Wc_eff + c2 * Wa + c3 * Wc_eff
    pts = raw["const_mul_mux4"]
    X = np.array([[1.0, p["wa"] * p["wc_eff"], p["wa"], p["wc_eff"]] for p in pts])
    y = np.array([p["area"] for p in pts])
    unit_costs["const_mul_mux4"] = fit_report("const_mul_mux4", X, y, ["const", "Wa*Wc_eff", "Wa", "Wc_eff"])

    # 5. Comparator: c0 + c1 * W
    pts = raw["comparator"]
    X = np.array([[1.0, p["w"]] for p in pts])
    y = np.array([p["area"] for p in pts])
    unit_costs["comparator"] = fit_report("comparator", X, y, ["const", "W"])

    # 6. Quantiser: q_rnd * W_rnd + q_out * W_out + q_ex * (sat * W_ex)
    pts = raw["quantiser"]
    X = np.array([[p["w_rnd"], p["out_w"], p["sat"] * p["w_ex"]] for p in pts])
    y = np.array([p["area"] for p in pts])
    unit_costs["quantiser"] = fit_report("quantiser", X, y, ["W_rnd", "W_out", "sat*W_ex"])

    # 7. Multiplexer: zero-intercept 2:1 mux (exact mux2_1 cell) and wide K:1 mux (K>=4)
    pts2 = [p for p in raw["mux"] if p["k"] == 2]
    X2 = np.array([[p["eq2_bits"]] for p in pts2])
    y2 = np.array([p["area"] for p in pts2])
    unit_costs["mux2"] = fit_report("mux2", X2, y2, ["W"])

    ptsk = [p for p in raw["mux"] if p["k"] > 2]
    Xk = np.array([[p["eq2_bits"]] for p in ptsk])
    yk = np.array([p["area"] for p in ptsk])
    unit_costs["mux_wide"] = fit_report("mux_wide", Xk, yk, ["(K-1)*W"])

    # 8. Flip-flop register bit
    for name in ["ff_sdffe", "ff_dffe", "ff_dff"]:
        pts = raw[name]
        X = np.array([[p["w"]] for p in pts])
        y = np.array([p["area"] for p in pts])
        unit_costs[name] = fit_report(name, X, y, ["W"])

    # 9. Storage (RAM) bit from existing sky130 calibration
    stor = json.loads((COST_DIR / "storage_calibration.json").read_text())
    unit_costs["storage"] = {
        "features": ["bits"],
        "coeffs": [round(float(stor["slope_um2_per_bit"]), 6)],
        "source": "hardware/link/cost/storage_calibration.json",
    }
    print(f"  {'storage':<18s}: bits={stor['slope_um2_per_bit']:.4f} um^2/bit (FF-equivalent)")

    out = {
        "liberty": str(SKY130_LIB),
        "unit_costs": unit_costs,
    }
    out_path = COST_DIR / "primitive_unit_costs.json"
    out_path.write_text(json.dumps(out, indent=2) + "\n")
    print(f"\nSaved {out_path} and {RESULTS_DIR / 'primitive_sweeps.json'}")


if __name__ == "__main__":
    main()
