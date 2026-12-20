"""Run MATLAB vector generation and the streaming receiver RTL comparisons."""

import argparse
from concurrent.futures import ThreadPoolExecutor
import csv
import json
import os
from pathlib import Path
import socket
import subprocess
import sys

TB = Path(__file__).resolve().parent
ROOT = TB.parents[3]
LINK = ROOT / "hardware/link"
RTL = LINK / "rtl"
HOST = socket.gethostname()
WIDE = LINK / "widths/wide_f1.json"
SHORT = "awgn_9600_2_1"
WIDE_CASES = (
    "awgn_9600_0.5_20", SHORT, "awgn_9600_3.5_2", "awgn_4800_2_2", "awgn_2400_2_2",
    "qs_7_1", "qs_7_4", "qs_7_8", "qs_7.5_1", "qs_7.5_4", "qs_7.5_8", "step", "hooks",
)
LOW_CASES = tuple(f"low_{rate}_{channel}" for rate in (4800, 2400)
                  for channel in ("awgn", "qs7", "qs75", "strong"))
NARROW_CASES = ("awgn_9600_2_2", "qs_7.5_4")
SOURCES = [
    RTL / (name + ".sv") for name in (
        "fx_primitives", "rx_pn_gen", "rx_agc", "rx_mf", "rx_delay_buf", "rx_searcher",
        "rx_fingers", "rx_pilot_ma", "rx_mrc_deint", "rx_viterbi", "rx_top",
    )
] + [TB / "tb_rx_top.sv"]
VECTOR_FIELDS = ["frames", "bit_errors", "active_frames", "vit_rail_codes", "stratum",
                 "gamma_db", "agc_changes"]
SIM_FIELDS = ["mf_samples", "agc_blocks", "decisions", "energy_pairs", "assignments",
              "hhat_symbols", "mrc_symbols", "vit_codes", "decoded_bits", "done_frames",
              "max_decision_clocks"]
CYCLE_FIELDS = ["max_pilot_cycles", "max_decoder_cycles", "max_decode_after_load"]


def logged(command, log, env=None):
    with log.open("w") as stream:
        result = subprocess.run(command, cwd=log.parent, env=env, stdout=stream,
                                stderr=subprocess.STDOUT, check=False)
    return result.returncode


def record(log, prefix, fields):
    for line in log.read_text().splitlines():
        if line.startswith(prefix + ","):
            values = line.split(",")[1:]
            if len(values) == len(fields):
                return dict(zip(fields, values))
    return {}


def generate(table, label, case_dir):
    case_dir.mkdir(parents=True, exist_ok=True)
    log = case_dir / "matlab.log"
    env = dict(os.environ, TOP_CASE=label, TOP_CASE_DIR=str(case_dir), TOP_WIDTH_TABLE=str(table),
               TOP_TB=str(TB), TOP_HOST=HOST)
    result = logged(["matlab", "-singleCompThread", "-batch",
                     "addpath(getenv('TOP_TB')); export_top"], log, env)
    return {} if result else record(log, "VECTOR", VECTOR_FIELDS)


def build(directory, simulator, sram22):
    log = directory / (simulator + "-build.log")
    definitions = ["-DLINK_SRAM22"] if sram22 else []
    if simulator == "verilator":
        executable = directory / "obj_dir/Vtb_rx_top"
        result = logged(["verilator", "--binary", "--timing", "--timescale", "1ns/1ns",
                         "-Wno-fatal", "-j", "2", "--top-module", "tb_rx_top",
                         *definitions, f"-I{directory}", f"-I{RTL}", "--Mdir", directory / "obj_dir",
                         *SOURCES], log)
        return [executable] if result == 0 else []
    executable = directory / "top.vvp"
    result = logged(["iverilog", "-g2012", "-s", "tb_rx_top", f"-I{directory}", f"-I{RTL}",
                     *definitions, "-o", executable, *SOURCES], log)
    return ["vvp", executable] if result == 0 else []


def compare(executable, directory, simulator, metadata, negative):
    row = {"simulator": simulator, "status": "PASS", "log": "", **metadata}
    if not metadata:
        row.update(status="VECTOR_FAIL", log=str(directory / "matlab.log"))
        return row
    if not executable:
        row.update(status="BUILD_FAIL", log=str(directory.parent / (simulator + "-build.log")))
        return row
    log = directory / (simulator + ("-negative" if negative else "") + ".log")
    row["vector_host"] = next(
        (line.rsplit(" on ", 1)[1] for line in (directory / "matlab.log").read_text().splitlines()
         if line.startswith("Generated ") and " on " in line), "")
    args = [f"+case={directory}"] + (["+negative"] if negative else [])
    result = logged([*executable, *args], log)
    row["log"] = str(log)
    if negative:
        signature = "MF sample 0 actual="
        row["status"] = "PASS" if result and signature in log.read_text() else "NEGATIVE_FAIL"
    else:
        counts = record(log, "PASS", SIM_FIELDS)
        row.update(counts)
        row.update(record(log, "CYCLES", CYCLE_FIELDS))
        if result or not counts:
            row["status"] = "MISMATCH"
    return row


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=ROOT / "results/link-rtl/top/regression")
    parser.add_argument("--jobs", type=int, default=6, help="Maximum concurrent MATLAB processes")
    parser.add_argument("--build-jobs", type=int, default=3,
                        help="Concurrent Verilator builds (two compiler jobs each)")
    parser.add_argument("--quick", action="store_true", help="Run the short wide Verilator case")
    parser.add_argument("--table", type=Path, action="append", help="Run selected random-width cases")
    parser.add_argument("--wide-only", action="store_true", help="Run the wide matrix and cross-checks")
    parser.add_argument("--full-table", type=Path, help="Run the full receiver matrix with this width table")
    low = parser.add_mutually_exclusive_group()
    low.add_argument("--low-rate", action="store_true", help="Append low-rate stress cases")
    low.add_argument("--low-only", action="store_true", help="Run only low-rate stress cases")
    parser.add_argument("--sram22", action="store_true", help="Enable SRAM22 on width tables that fit")
    parser.add_argument("--reuse-vectors", action="store_true", help="Reuse MATLAB vectors from this output directory")
    parser.add_argument("--reuse-build", action="store_true", help="Reuse simulators from this output directory")
    parser.add_argument("--vectors-only", action="store_true", help="Generate MATLAB vectors for replay on another host")
    args = parser.parse_args()
    if (args.low_only or args.low_rate) and not args.full_table:
        parser.error("choose a --full-table for low-rate tests")
    if args.full_table and (args.table or args.quick or args.wide_only):
        parser.error("--full-table already selects a single table and the full case matrix")
    matlab_limit = 18 if args.vectors_only and HOST == "cherry-server" else 8
    if not 1 <= args.jobs <= matlab_limit:
        parser.error(f"--jobs must be between 1 and {matlab_limit}")
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=True)
    random_dir = LINK / "widths/random"
    manifest = json.loads((random_dir / "manifest.json").read_text())
    main_table = args.full_table.resolve() if args.full_table else WIDE
    cases = LOW_CASES if args.low_only else WIDE_CASES + (LOW_CASES if args.low_rate else ())
    tables = [(main_table, (SHORT,) if args.quick else cases)]
    if args.table:
        tables = [(path.resolve(), NARROW_CASES) for path in args.table]
    elif not args.quick and not args.wide_only and not args.full_table:
        tables += [(random_dir / name, NARROW_CASES) for name in manifest["files"]]
    if args.vectors_only:
        with ThreadPoolExecutor(args.jobs) as vectors:
            jobs = [(table, label, output / table.stem / label)
                    for table, cases in tables for label in cases]
            results = [vectors.submit(generate, *job) for job in jobs]
            for (table, label, _), result in zip(jobs, results):
                print(f"{table.stem} {label} {'VECTOR' if result.result() else 'VECTOR_FAIL'}", flush=True)
        return int(not all(result.result() for result in results))

    full_wide = not args.quick and not args.table and not args.low_only
    with ThreadPoolExecutor(args.jobs) as vectors, ThreadPoolExecutor(args.build_jobs) as builders:
        vector_results = {}
        build_results = {}
        simulator_build = reuse_build if args.reuse_build else build
        for table, cases in tables:
            directory = output / table.stem
            if not args.reuse_build:
                directory.mkdir(parents=True, exist_ok=True)
                subprocess.run([sys.executable, LINK / "scripts/gen_width_pkg.py", table,
                                "-o", directory / "link_width_pkg.svh"], check=True,
                               stdout=subprocess.DEVNULL)
            build_results[(table, "verilator")] = builders.submit(
                simulator_build, directory, "verilator", args.sram22)
            for label in cases:
                case_dir = directory / label
                if args.reuse_vectors:
                    vector_results[(table, label)] = vectors.submit(reuse_vectors, case_dir)
                else:
                    vector_results[(table, label)] = vectors.submit(generate, table, label, case_dir)
        if full_wide:
            build_results[(main_table, "iverilog")] = builders.submit(
                simulator_build, output / main_table.stem, "iverilog", args.sram22)
        with ThreadPoolExecutor(4) as runners:
            cases_to_run = [(table, label, "verilator", False)
                            for table, cases in tables for label in cases]
            if full_wide:
                cases_to_run.insert(0, (main_table, SHORT, "iverilog", False))
                cases_to_run.insert(0, (main_table, SHORT, "verilator", True))

            def run_one(item):
                table, label, simulator, negative = item
                metadata = vector_results[(table, label)].result()
                executable = build_results[(table, simulator)].result()
                row = compare(executable, output / table.stem / label, simulator, metadata, negative)
                case = label + ("_1lsb_negative" if negative else "")
                print(f"{table.stem:10s} {case:26s} {simulator:9s} {row['status']} {row['log']}", flush=True)
                return {"table": table.stem, "case": case, "host": HOST, **row}

            with (output / "summary.csv").open("w", newline="") as stream:
                writer = csv.DictWriter(
                    stream, fieldnames=["table", "case", "host", "vector_host", "simulator", "status", "log",
                                        *VECTOR_FIELDS, *SIM_FIELDS, *CYCLE_FIELDS])
                writer.writeheader()
                failed = False
                for row in runners.map(run_one, cases_to_run):
                    writer.writerow(row)
                    stream.flush()
                    failed |= row["status"] != "PASS"
    return int(failed)


def reuse_vectors(directory):
    log = directory / "matlab.log"
    return record(log, "VECTOR", VECTOR_FIELDS) if log.is_file() else {}


def reuse_build(directory, simulator, _sram22):
    if simulator == "verilator":
        executable = directory / "obj_dir/Vtb_rx_top"
        return [executable] if executable.is_file() else []
    executable = directory / "top.vvp"
    return ["vvp", executable] if executable.is_file() else []


if __name__ == "__main__":
    sys.exit(main())
