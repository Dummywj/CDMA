#!/usr/bin/env python3
"""Build both RTL memory configurations and replay seeded MATLAB vectors."""
from concurrent.futures import ThreadPoolExecutor
import hashlib
import os
from pathlib import Path
import subprocess

from run import OUT, matlab_slot

LINK = Path("hardware/link").resolve()
RTL = LINK / "rtl"
TB = LINK / "tb/top"
TABLE = LINK / "widths/heuristic/heuristic_aggressive.json"
SOURCES = [RTL / f"{module}.sv" for module in (
    "fx_primitives", "rx_pn_gen", "rx_agc", "rx_mf", "rx_delay_buf",
    "rx_searcher", "rx_fingers", "rx_pilot_ma", "rx_mrc_deint", "rx_viterbi", "rx_top",
)]
CASES = ("awgn_9600_2_1", "qs_7.5_8")


def logged(command, log, env=None):
    with log.open("w") as stream:
        subprocess.run(["nice", "-n", "10", *command], env=env, stdout=stream,
                       stderr=subprocess.STDOUT, check=True)


def export_vectors(out, case):
    case_dir = out / case
    case_dir.mkdir(exist_ok=True)
    env = dict(os.environ, TOP_CASE=case, TOP_CASE_DIR=str(case_dir), TOP_WIDTH_TABLE=str(TABLE))
    with matlab_slot():
        logged(["matlab", "-singleCompThread", "-batch", f"addpath('{TB}'); export_top"],
               case_dir / "matlab.log", env)


def build(out, name, defines):
    build_dir = out / name
    build_dir.mkdir(exist_ok=True)
    common = ["verilator", "-Wno-fatal", *defines, f"-I{out}", f"-I{RTL}"]
    logged([*common, "--lint-only", "--top-module", "rx_top", *SOURCES], build_dir / "lint.log")
    logged([*common, "--binary", "--timing", "--timescale", "1ns/1ns", "--top-module",
            "tb_rx_top", "-j", "2", "--Mdir", build_dir / "obj", *SOURCES, TB / "tb_rx_top.sv"],
           build_dir / "build.log")
    return build_dir


def main():
    digest = hashlib.sha256(TABLE.read_bytes()).hexdigest()[:12]
    out = (OUT / "rtl" / f"aggressive_{digest}").resolve()
    out.mkdir(parents=True, exist_ok=True)
    logged(["python3", LINK / "scripts/gen_width_pkg.py", TABLE, "-o", out / "link_width_pkg.svh"],
           out / "width.log")
    with ThreadPoolExecutor(max_workers=4) as executor:
        vectors = {case: executor.submit(export_vectors, out, case) for case in CASES}
        builds = [executor.submit(build, out, "dff", []),
                  executor.submit(build, out, "sram22", ["-DLINK_SRAM22"])]
        for future in builds:
            build_dir = future.result()
            for case in CASES:
                vectors[case].result()
                log = build_dir / f"{case}.log"
                logged([build_dir / "obj/Vtb_rx_top", f"+case={out / case}"], log)
                line = next(line for line in log.read_text().splitlines() if line.startswith("PASS,"))
                print(f"{build_dir.name} {case} {line}", flush=True)


if __name__ == "__main__":
    main()
