#!/usr/bin/env python3
"""Measure flattened sky130 receiver area and attribute cells to RTL scopes."""

import argparse
from collections import defaultdict
import json
import math
import os
from pathlib import Path
import re
import subprocess
import sys
import time

ROOT = Path(__file__).resolve().parents[3]
LINK = ROOT / "hardware/link"
sys.path.insert(0, str(LINK / "cost"))
from link_structural_cost import estimate_structural_area
from synth_module import MODULE_FILES, RTL_DIR, SKY130_LIB, _extract_resources, generate_svh

SCOPES = dict(u_pn="rx_pn_gen", u_agc="rx_agc", u_mf="rx_mf", u_delay="rx_delay_buf",
              u_search="rx_searcher", u_fingers="rx_fingers", u_ma="rx_pilot_ma",
              u_mrc="rx_mrc_deint", u_viterbi="rx_viterbi")
SCOPE_PATTERN = re.compile(r"\\?(" + "|".join(SCOPES) + r")\.")
TOP_SCOPE = "rx_top_control"
TOP = "rx_top"
LIB = Path(os.environ.get("SKY130_LIBERTY", SKY130_LIB))
SOURCE_PATTERN = re.compile(r"\b(" + "|".join(SCOPES.values()) + r")\.sv:")


def module_scope(name):
    match = SCOPE_PATTERN.search(name)
    return SCOPES[match[1]] if match else None


def source_scope(cell):
    match = SOURCE_PATTERN.search(cell["attributes"].get("src", ""))
    return match[1] if match else None


def top_cells(path):
    return json.loads(path.read_text())["modules"][TOP]["cells"]


def run_yosys(work, commands):
    script = work / "synth.ys"
    script.write_text(commands)
    with (work / "yosys.log").open("w") as log:
        subprocess.run(["yosys", "-Q", "-T", "-s", script.name], cwd=work,
                       stdout=log, stderr=subprocess.STDOUT, check=True)


def liberty_areas():
    areas = {}
    key = None
    for line in LIB.open():
        cell = re.match(r'\s*cell\s*\(\s*"?([\w]+)"?\s*\)', line)
        area = re.match(r"\s*area\s*:\s*([\d.]+)", line)
        if cell:
            key = cell[1]
        elif area and key:
            areas[key] = float(area[1])
            key = None
    return areas


def connections(cell, direction):
    return [bit for port, bits in cell["connections"].items()
            if cell["port_directions"][port] == direction
            for bit in bits if isinstance(bit, int)]


def cell_areas_by_scope(before, mapped, areas, port_bits, net_scopes):
    # ABC discards original cell names. Where ABC keeps an original net,
    # use its original driving cell; otherwise use its first downstream scope.
    anchors = {}
    for name, cell in before.items():
        scope = module_scope(name) or source_scope(cell)
        for bit in connections(cell, "output"):
            if scope:
                anchors[bit] = scope
    for bit, scopes in net_scopes.items():
        if len(scopes) == 1 and bit not in anchors:
            anchors[bit] = next(iter(scopes))
    result = dict.fromkeys([*SCOPES.values(), TOP_SCOPE], 0.)
    drivers = {}
    downstream = defaultdict(set)
    unknown = set()
    for name, cell in mapped.items():
        if name.startswith("$abc$"):
            unknown.add(name)
            for bit in connections(cell, "output"):
                drivers[bit] = name
                if bit in anchors:
                    downstream[name].add(anchors[bit])
                elif bit in port_bits:
                    downstream[name].add(TOP_SCOPE)
        else:
            scope = module_scope(name) or source_scope(cell) or TOP_SCOPE
            area = areas[cell["type"]] if cell["type"] != "$mem_v2" else 0
            result[scope] += area
    predecessors = {
        name: {drivers[bit] for bit in connections(cell, "input") if bit in drivers}
        for name, cell in mapped.items()
    }
    todo = list(unknown)
    for name, cell in mapped.items():
        if name not in unknown:
            for prev in predecessors[name]:
                if not downstream[prev]:
                    downstream[prev].add(module_scope(name) or source_scope(cell) or TOP_SCOPE)
                    todo.append(prev)
    anchored = {name for name in unknown
                if any(bit in anchors for bit in connections(mapped[name], "output"))}
    while todo:
        name = todo.pop()
        scopes = downstream[name]
        if not scopes:
            continue
        for prev in predecessors[name] - anchored:
            other = downstream[prev]
            if not scopes <= other:
                other.update(scopes)
                todo.append(prev)
    for name in unknown:
        scopes = downstream[name] or {TOP_SCOPE}
        area = areas[mapped[name]["type"]] / len(scopes)
        for scope in scopes:
            result[scope] += area
    area_without_scope = sum(areas[mapped[name]["type"]] for name in unknown if not downstream[name])
    return result, area_without_scope


def synthesize(table, work, map_mem):
    work.mkdir(parents=True, exist_ok=True)
    (work / "link_width_pkg.svh").write_text(generate_svh(table))
    sources = MODULE_FILES[TOP]
    for source in sources:
        text = (RTL_DIR / source).read_text()
        (work / source).write_text(re.sub(r"\balways_comb\b", "always @*", text))
    memory = "memory" if map_mem else "memory -nomap"
    read = "".join(f"read_verilog -sv -I. {source}\n" for source in sources)
    run_yosys(work, f"""{read}hierarchy -check -top {TOP}
proc
flatten
opt
wreduce
{memory}
opt_clean
write_json generic.json
techmap
opt
dfflibmap -liberty "{LIB}"
write_json preabc.json
abc -fast -liberty "{LIB}"
opt_clean
stat -liberty "{LIB}"
read_liberty -lib -ignore_miss_func "{LIB}"
write_json mapped.json
""")


def analyze(work, expected_modules):
    preabc_top = json.loads((work / "preabc.json").read_text())["modules"][TOP]
    mapped_top = json.loads((work / "mapped.json").read_text())["modules"][TOP]
    preabc = preabc_top["cells"]
    mapped = mapped_top["cells"]
    # Separate write_json calls can renumber signal bits. Resolve pre-ABC
    # origins by net name and position using the net names present in both.
    before_nets = preabc_top["netnames"]
    after_nets = mapped_top["netnames"]
    reverse_bits = defaultdict(set)
    for name in before_nets.keys() & after_nets.keys():
        b = before_nets[name]["bits"]
        a = after_nets[name]["bits"]
        for before_bit, after_bit in zip(b, a, strict=True):
            if isinstance(before_bit, int) and isinstance(after_bit, int):
                reverse_bits[before_bit].add(after_bit)
    for name, cell in preabc.items():
        # The external dff cells have no declared ports in the pre-ABC dump.
        if "port_directions" not in cell:
            cell["port_directions"] = mapped.get(name, {"port_directions": {}})["port_directions"]
        for port, direction in cell["port_directions"].items():
            if direction == "output":
                cell["connections"][port] = [
                    after_bit for bit in cell["connections"][port] for after_bit in reverse_bits.get(bit, ())
                ]
    areas = liberty_areas()
    output_bits = {bit for port in mapped_top["ports"].values()
                   if port["direction"] == "output" for bit in port["bits"]}
    net_scopes = defaultdict(set)
    for name, net in after_nets.items():
        scope = module_scope(name) if not net["hide_name"] else None
        if scope:
            for bit in net["bits"]:
                if isinstance(bit, int):
                    net_scopes[bit].add(scope)
    scopes, unassigned = cell_areas_by_scope(preabc, mapped, areas, output_bits, net_scopes)
    assert scopes.keys() == expected_modules.keys(), scopes
    log = (work / "yosys.log").read_text()
    total = float(re.findall(r"Chip area for module [^:]+:\s*([\d.]+)", log)[-1])
    assert math.isclose(sum(scopes.values()), total, abs_tol=0.01)
    _, memories = _extract_resources(top_cells(work / "generic.json"))
    return dict(area=total, per_module=scopes, unassigned_abc_area=unassigned, memories=memories)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("table", type=Path)
    parser.add_argument("--output", type=Path, default=ROOT / "results/link-verify/synthesis")
    parser.add_argument("--reuse-netlists", action="store_true")
    args = parser.parse_args()
    area_dir = args.output / args.table.stem
    width = json.loads(args.table.read_text())
    model = estimate_structural_area(width, include_sensitivity=False)
    started = time.monotonic()
    results = {"model": model}
    for key, map_mem in (("nomap", False), ("mapped", True)):
        work = area_dir / key
        if not args.reuse_netlists or not (work / "mapped.json").is_file():
            synthesize(width, work, map_mem)
        results[key] = analyze(work, model["per_module"])
        (area_dir / "summary.json").write_text(json.dumps(results, indent=2) + "\n")
    results["seconds"] = time.monotonic() - started
    (area_dir / "summary.json").write_text(json.dumps(results, indent=2) + "\n")
    print(f"{args.table.stem}: {results['nomap']['area']:.2f} logic, "
          f"{results['mapped']['area']:.2f} all mapped, {results['seconds']:.1f}s")


if __name__ == "__main__":
    main()
