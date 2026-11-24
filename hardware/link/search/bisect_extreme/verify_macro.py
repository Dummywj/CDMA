#!/usr/bin/env python3
"""Map flattened LINK_SRAM22 RTL and account for instantiated macro area."""

import argparse
from collections import Counter
import json
import os
from pathlib import Path
import re
import sys

from measure import table_key, write_json
from slot import OUT, ROOT, run

sys.path.insert(0, str(ROOT / "hardware/link/verify"))
from synthesis import LIB, MODULE_FILES, RTL_DIR, TOP, generate_svh

MACRO_LIBRARIES = {
    "sram22_128x16m4w8": "SRAM22_LIB_128X16",
    "sram22_256x32m4w8": "SRAM22_LIB_256",
    "sram22_512x8m8w1": "SRAM22_LIB_512X8",
    "sram22_512x32m4w8": "SRAM22_LIB_512",
}


def installed_macro_libs():
    return {macro: Path(os.environ[var]) for macro, var in MACRO_LIBRARIES.items() if var in os.environ}


def area_from_liberty(path, target):
    source = path.read_text()
    cells = list(re.finditer(r'\bcell\s*\(\s*"?([^"\s)]+)"?\s*\)\s*\{', source))
    for index, cell in enumerate(cells):
        if cell[1] == target:
            end = cells[index + 1].start() if index + 1 < len(cells) else len(source)
            area = re.search(r"\barea\s*:\s*([\d.eE+-]+)", source[cell.end():end])
            if not area or float(area[1]) <= 0:
                raise ValueError(f"No positive area for {target} in {path}")
            return float(area[1])
    raise ValueError(f"No cell for {target} in {path}")


def synth_macro(table, output, libs, deadline=None):
    output.mkdir(parents=True, exist_ok=True)
    (output / "link_width_pkg.svh").write_text(generate_svh(json.loads(table.read_text())))
    (output / "sram22_256x32m4w8.svh").write_bytes((RTL_DIR / "sram22_256x32m4w8.svh").read_bytes())
    read = ""
    for source in MODULE_FILES[TOP]:
        content = re.sub(r"\balways_comb\b", "always @*", (RTL_DIR / source).read_text())
        (output / source).write_text(content)
        read += f"read_verilog -sv -D LINK_SRAM22 -I. {source}\n"
    script = output / "synth.ys"
    script.write_text(f"""{read}hierarchy -check -top {TOP}
proc
flatten
opt
wreduce
memory
opt_clean
techmap
opt
dfflibmap -liberty "{LIB}"
abc -fast -liberty "{LIB}"
opt_clean
stat -liberty "{LIB}"
select -write macros.txt t:sram22_*
select -clear
read_liberty -lib -ignore_miss_func "{LIB}"
write_json mapped.json
""")
    log_path = output / "yosys.log"
    with log_path.open("w") as log:
        run(["yosys", "-Q", "-T", "-s", script.name], cwd=output, stdout=log, stderr=log,
            check=True, deadline=deadline)
    log = log_path.read_text()
    cell_area = float(re.findall(r"Chip area for module [^:]+:\s*([\d.]+)", log)[-1])
    cells = json.loads((output / "mapped.json").read_text())["modules"][TOP]["cells"]
    macros = Counter(cell["type"] for cell in cells.values() if cell["type"].startswith("sram22_"))
    macro_areas = {kind: area_from_liberty(libs[kind], kind) for kind in macros if kind in libs}
    result = {
        "table_key": table_key(table), "sky130_cells_um2": cell_area, "macros": dict(macros),
        "unit_macro_area_um2": macro_areas,
        "total_um2": cell_area + sum(count * macro_areas[kind] for kind, count in macros.items())
        if macros.keys() <= macro_areas.keys() else None,
    }
    write_json(output / "summary.json", result)
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("table", type=Path)
    parser.add_argument("--output", type=Path)
    parser.add_argument("--macro-lib", nargs=2, action="append", default=[],
                        metavar=("MACRO", "LIBERTY"))
    args = parser.parse_args()
    libs = {**installed_macro_libs(), **{kind: Path(path) for kind, path in args.macro_lib}}
    result = synth_macro(args.table, (args.output or OUT / "sram22" / args.table.stem).resolve(), libs)
    print(json.dumps(result), flush=True)


if __name__ == "__main__":
    main()
