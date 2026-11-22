#!/usr/bin/env python3
"""Calibrate sky130 flip-flop storage area per bit by synthesising small RAM arrays as FFs."""
import json
from pathlib import Path
import re
import subprocess
import tempfile

SKY130_LIB = Path("/usr/local/share/yosys/liberty/sky130_fd_sc_hd/sky130_fd_sc_hd__tt_025C_1v80.lib")
OUT_JSON = Path(__file__).resolve().parent / "storage_calibration.json"

ARRAY_SV = """
module ff_mem_bench #(parameter int DEPTH = {depth}, parameter int WIDTH = {width}) (
    input  logic clk,
    input  logic we,
    input  logic [$clog2(DEPTH)-1:0] waddr,
    input  logic [$clog2(DEPTH)-1:0] raddr,
    input  logic [WIDTH-1:0] wdata,
    output logic [WIDTH-1:0] rdata
);
    logic [WIDTH-1:0] mem [0:DEPTH-1];
    always_ff @(posedge clk) begin
        if (we) mem[waddr] <= wdata;
        rdata <= mem[raddr];
    end
endmodule
"""

POINTS = [
    (32, 8),
    (32, 16),
    (32, 32),
    (64, 8),
    (64, 16),
    (64, 32),
    (128, 8),
    (128, 16),
]


def measure_ff_array(depth: int, width: int) -> dict:
    with tempfile.TemporaryDirectory(prefix="yosys_ffmem_") as td:
        work = Path(td)
        sv = work / "ff_mem_bench.sv"
        sv.write_text(ARRAY_SV.format(depth=depth, width=width))
        ys = work / "synth.ys"
        ys.write_text(f"""
read_verilog -sv "{sv}"
hierarchy -check -top ff_mem_bench
proc
opt
memory
opt
techmap
opt
dfflibmap -liberty "{SKY130_LIB}"
abc -fast -liberty "{SKY130_LIB}"
opt_clean
stat -liberty "{SKY130_LIB}"
""")
        proc = subprocess.run(
            ["yosys", "-s", str(ys)],
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
            check=True,
        )
        m = re.findall(r"Chip area for module [^:]+:\s*([\d.]+)", proc.stdout)
        area = float(m[-1])
        bits = depth * width
        return {
            "depth": depth,
            "width": width,
            "bits": bits,
            "area": area,
            "area_per_bit": area / bits,
        }


def main():
    rows = []
    for d, w in POINTS:
        r = measure_ff_array(d, w)
        rows.append(r)
        print(f"FF array {d:3d}x{w:2d} ({r['bits']:4d} bits): {r['area']:10.2f} um^2 -> {r['area_per_bit']:.3f} um^2/bit", flush=True)

    # Fit area = c0 + c_bit * bits via ordinary least squares
    xs = [r["bits"] for r in rows]
    ys = [r["area"] for r in rows]
    n = len(rows)
    mx = sum(xs) / n
    my = sum(ys) / n
    slope = sum((x - mx) * (y - my) for x, y in zip(xs, ys)) / sum((x - mx) ** 2 for x in xs)
    intercept = my - slope * mx
    mean_per_bit = sum(r["area_per_bit"] for r in rows) / n

    result = {
        "liberty": str(SKY130_LIB),
        "points": rows,
        "slope_um2_per_bit": round(slope, 4),
        "intercept_um2": round(intercept, 4),
        "mean_um2_per_bit": round(mean_per_bit, 4),
    }
    OUT_JSON.write_text(json.dumps(result, indent=2) + "\n")
    print(f"Calibrated FF-array slope: {slope:.4f} um^2/bit (mean: {mean_per_bit:.4f} um^2/bit)")


if __name__ == "__main__":
    main()
