#!/usr/bin/env python3
"""Generate canonical MATLAB vectors and compare both DFF and SRAM22 RTL."""

import argparse
from concurrent.futures import ThreadPoolExecutor
from functools import partial
from pathlib import Path
import subprocess
import sys

from measure import write_json
from slot import OUT, ROOT, run

LINK = ROOT / "hardware/link"
sys.path.insert(0, str(LINK / "tb/top"))
import regression

CASES = ("awgn_9600_2_2", "qs_7.5_8")


def logged(command, log, env=None, deadline=None):
    command = list(command)
    if "-j" in command:
        command[command.index("-j") + 1] = "1"
    with log.open("w") as stream:
        return run(command, cwd=log.parent, env=env, stdout=stream, stderr=stream,
                   deadline=deadline).returncode


def check(table, output, deadline=None):
    launch = partial(logged, deadline=deadline)
    regression.logged = launch
    output.mkdir(parents=True, exist_ok=True)
    header = output / "link_width_pkg.svh"
    command = [sys.executable, LINK / "scripts/gen_width_pkg.py", table, "-o", header]
    with (output / "gen-width.log").open("w") as log:
        result = subprocess.run(command, cwd=output, stdout=log, stderr=log, check=False).returncode
    if result:
        raise RuntimeError(f"Width package generation exited {result}")

    vectors_dir = output / "vectors"
    vectors_dir.mkdir(exist_ok=True)
    with ThreadPoolExecutor(4) as executor:
        vectors = {case: executor.submit(regression.generate, table, case, vectors_dir / case)
                   for case in CASES}
        builds = {}
        lints = {}
        for flavor, macro in (("dff", False), ("sram22", True)):
            directory = output / flavor
            directory.mkdir(exist_ok=True)
            (directory / header.name).write_bytes(header.read_bytes())
            definitions = ["-DLINK_SRAM22"] if macro else []
            lints[flavor] = executor.submit(
                launch, ["verilator", "--lint-only", "--timing", "-Wno-fatal",
                         "--timescale", "1ns/1ns", "--top-module", "tb_rx_top",
                         f"-I{directory}", f"-I{regression.RTL}", *definitions, *regression.SOURCES],
                directory / "lint.log")
            builds[flavor] = executor.submit(regression.build, directory, "verilator", macro)
        metadata = {case: future.result() for case, future in vectors.items()}
        executables = {flavor: future.result() for flavor, future in builds.items()}
        summaries = {flavor: {"lint_exit": future.result(),
                              "lint_warnings": (output / flavor / "lint.log").read_text().count("%Warning")}
                     for flavor, future in lints.items()}
        for flavor, exe in executables.items():
            tasks = []
            for case in CASES:
                work = output / flavor / case
                work.mkdir(exist_ok=True)
                for vector in (vectors_dir / case).iterdir():
                    if vector.is_file() and not (work / vector.name).exists():
                        (work / vector.name).symlink_to(vector)
                tasks.append((case, executor.submit(regression.compare, exe, work, "verilator",
                                                    metadata[case], False)))
            summaries[flavor]["cases"] = {case: task.result() for case, task in tasks}
    summary = {"gen_width_exit": result, "variants": summaries}
    write_json(output / "summary.json", summary)
    return all(v["lint_exit"] == 0 and all(c["status"] == "PASS" for c in v["cases"].values())
               for v in summaries.values())


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("table", type=Path)
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    table = args.table.resolve()
    return 0 if check(table, (args.output or OUT / "rtl" / table.stem).resolve()) else 1


if __name__ == "__main__":
    sys.exit(main())
