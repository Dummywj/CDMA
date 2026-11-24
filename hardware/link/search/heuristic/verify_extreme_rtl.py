#!/usr/bin/env python3
"""Generate widths, replay native MATLAB vectors with both memory modes, and map area."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import hashlib
import itertools
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys

from check_aggressive_rtl import CASES, LINK, RTL, SOURCES, TB
from extreme_eval import BEST, RACE, atomic_json, logged

DEFAULT_LIBERTY = Path("/usr/local/share/yosys/liberty/sky130_fd_sc_hd/"
                       "sky130_fd_sc_hd__tt_025C_1v80.lib")


def width_dir(table):
    digest = hashlib.sha256(table.read_bytes()).hexdigest()[:12]
    out = (RACE / "hardware" / digest).resolve()
    out.mkdir(parents=True, exist_ok=True)
    with (out / "width.log").open("w") as stream:
        subprocess.run([sys.executable, LINK / "scripts/gen_width_pkg.py", table,
                        "-o", out / "link_width_pkg.svh"], check=True, stdout=stream)
    return out


def vectors(table, out, case):
    directory = out / case
    directory.mkdir(exist_ok=True)
    log = directory / "matlab.log"
    if not log.exists() or "VECTOR," not in log.read_text():
        env = dict(os.environ, TOP_CASE=case, TOP_CASE_DIR=str(directory), TOP_WIDTH_TABLE=str(table))
        logged(["matlab", "-singleCompThread", "-batch", f"addpath('{TB}'); export_top"], log, env)
    return directory


def build(out, mode):
    directory = out / mode
    directory.mkdir(exist_ok=True)
    args = ["verilator", "-Wno-fatal", f"-I{out}", f"-I{RTL}"]
    if mode == "sram22":
        args.append("-DLINK_SRAM22")
    logged([*args, "--lint-only", "--top-module", "rx_top", *SOURCES], directory / "lint.log")
    executing = directory / "obj/Vtb_rx_top"
    if not executing.exists():
        logged([*args, "--binary", "--timing", "--timescale", "1ns/1ns", "--top-module", "tb_rx_top",
                "-j", "1", "--Mdir", directory / "obj", *SOURCES, TB / "tb_rx_top.sv"],
               directory / "build.log")
    return executing


def verify(table, out, jobs):
    modes = ("dff", "sram22")
    with ThreadPoolExecutor(max_workers=jobs) as pool:
        vector_jobs = {case: pool.submit(vectors, table, out, case) for case in CASES}
        build_jobs = {mode: pool.submit(build, out, mode) for mode in modes}
        comparisons = {}
        for mode, case in itertools.product(modes, CASES):
            executable = build_jobs[mode].result()
            case_dir = vector_jobs[case].result()
            log = out / mode / f"{case}.log"
            comparisons[(mode, case)] = pool.submit(logged, [executable, f"+case={case_dir}"], log), log
        result = {mode: {} for mode in modes}
        for (mode, case), (task, log) in comparisons.items():
            task.result()
            lines = log.read_text().splitlines()
            result[mode][case] = [line for line in lines if line.startswith(("PASS,", "CYCLES,"))]
            if not any(line.startswith("PASS,") for line in result[mode][case]):
                raise RuntimeError(f"Missing bit-exact PASS record in {log}")
    atomic_json(out / "rtl.json", result)
    return result


def map_area(out, mode, liberty, macro_areas):
    directory = out / f"mapped-{mode}"
    directory.mkdir(exist_ok=True)
    result_file = directory / "area.json"
    definitions = "-DLINK_SRAM22 " if mode == "sram22" else ""
    liberty = liberty.resolve()
    stat = directory / "stat.json"
    flow = directory / "synth.ys"
    # Yosys may look for includes next to an input source. Stage the package
    # alongside the source copies so the checked-in wide package is out of scope.
    for source in (*SOURCES, RTL / "sram22_256x32m4w8.svh", out / "link_width_pkg.svh"):
        shutil.copyfile(source, directory / source.name)
    flow.write_text(
        f'read_verilog -sv {definitions}-I. '
        + " ".join(p.name for p in SOURCES)
        + '\nhierarchy -check -top rx_top\nsynth -top rx_top -flatten\n'
        + f'dfflibmap -liberty "{liberty}"\nabc -fast -liberty "{liberty}"\nopt_clean\n'
        + f'tee -o stat.json stat -json -liberty "{liberty}"\nstat -liberty "{liberty}"\n'
    )
    if not result_file.exists():
        logged(["yosys", "-Q", "-T", "-s", flow], directory / "yosys.log", cwd=directory)
    raw = json.loads(stat.read_text())
    design = raw["design"]
    macros = {name: count for name, count in design["num_cells_by_type"].items()
              if name.startswith("sram22_")}
    row = {"yosys": raw["creator"], "liberty": str(liberty), "cells": design["num_cells"],
           "sky130_stdcell_um2": design.get("area", raw["modules"]["\\rx_top"]["area"]),
           "macro_counts": macros}
    if all(name in macro_areas for name in macros):
        row["macro_um2"] = sum(count * macro_areas[name] for name, count in macros.items())
        row["total_um2"] = row["sky130_stdcell_um2"] + row["macro_um2"]
    atomic_json(result_file, row)
    return row


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("table", type=Path, nargs="?", default=BEST)
    parser.add_argument("--rtl", action="store_true")
    parser.add_argument("--synth", action="append", choices=("dff", "sram22"))
    parser.add_argument("--liberty", type=Path, default=DEFAULT_LIBERTY)
    parser.add_argument("--macro-areas", type=Path, help="JSON mapping of physical macro names to area in um2")
    parser.add_argument("--jobs", type=int, choices=range(1, 8), default=4)
    args = parser.parse_args()
    if not (args.rtl or args.synth):
        parser.error("Specify --rtl, --synth, or both")
    table = args.table.resolve()
    out = width_dir(table)
    print(out, flush=True)
    if args.rtl:
        print(json.dumps(verify(table, out, args.jobs), indent=2), flush=True)
    macro_areas = json.loads(args.macro_areas.read_text()) if args.macro_areas else {}
    for mode in args.synth or ():
        print(json.dumps(map_area(out, mode, args.liberty, macro_areas), indent=2), flush=True)


if __name__ == "__main__":
    main()
