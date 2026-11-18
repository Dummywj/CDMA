"""Measure stage resources and standard-cell area, preserving inferred RAM."""
import argparse
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from hashlib import sha256
import json
from pathlib import Path
import re
import subprocess

from calibrate import LIBRARIES, ROOT

COST_DIR = Path(__file__).resolve().parent
RTL = ROOT / "hardware/rtl"
WEIGHTS = ROOT / "hardware/results/stage1/operator_weights.json"
BASELINE = ROOT / "hardware/results/stage1/resources.json"
RESOURCE_KEYS = (
    "adders",
    "add_bits",
    "arithmetic_comparators",
    "compare_bits",
    "multipliers",
    "mul_operand_products",
    "register_bits",
    "inferred_memory_bits",
)


def run(script, log):
    path = log.with_suffix(".ys")
    path.write_text(script)
    with log.open("w") as output:
        completed = subprocess.run(
            ["yosys", "-s", str(path)], stdout=output, stderr=subprocess.STDOUT
        )
    if completed.returncode:
        errors = [line for line in log.read_text().splitlines() if line.startswith("ERROR:")]
        detail = errors[-1] if errors else f"exit {completed.returncode}"
        raise RuntimeError(f"Yosys failed for {log.parent.name}: {detail} ({log})")


def parameters(cell):
    return {
        key: int(value, 2)
        for key, value in cell["parameters"].items()
        if isinstance(value, str) and re.fullmatch("[01]+", value)
    }


def resources_for(cells):
    resources = dict.fromkeys(RESOURCE_KEYS, 0)
    memories = []
    for name, cell in sorted(cells.items()):
        cell_type = cell["type"]
        param = parameters(cell)
        if cell_type == "$mul":
            resources["multipliers"] += 1
            resources["mul_operand_products"] += param["A_WIDTH"] * param["B_WIDTH"]
        elif cell_type in {"$add", "$sub", "$neg"}:
            resources["adders"] += 1
            resources["add_bits"] += max(param["A_WIDTH"], param.get("B_WIDTH", 0))
        elif cell_type in {"$lt", "$le", "$gt", "$ge"}:
            resources["arithmetic_comparators"] += 1
            resources["compare_bits"] += max(param["A_WIDTH"], param["B_WIDTH"])
        elif "dff" in cell_type:
            resources["register_bits"] += param["WIDTH"]
        elif cell_type == "$mem_v2":
            bits = param["WIDTH"] * param["SIZE"]
            resources["inferred_memory_bits"] += bits
            memories.append({
                "name": name,
                "width": param["WIDTH"],
                "depth": param["SIZE"],
                "bits": bits,
                "read_ports": param["RD_PORTS"],
                "write_ports": param["WR_PORTS"],
                "clocked_read_ports": param.get("RD_CLK_ENABLE", 0).bit_count(),
                "clocked_write_ports": param.get("WR_CLK_ENABLE", 0).bit_count(),
            })
    return resources, memories


def map_area(rtlil, work):
    areas = {}
    for library, path in LIBRARIES.items():
        log = work / f"{library}.log"
        run(
            f'read_rtlil "{rtlil}"\ntechmap\nopt\ndfflibmap -liberty "{path}"\n'
            f'abc -fast -liberty "{path}"\nclean\nstat -liberty "{path}"\n',
            log,
        )
        source = log.read_text()
        unknown = set(re.findall(r"Area for cell type (\S+) is unknown!", source))
        if unknown - {"$mem_v2"}:
            raise ValueError(f"Unexpected unmapped cells in {log}: {sorted(unknown)}")
        area = re.search(r"Chip area for module [^:]+:\s*([\d.]+)", source)
        if area is None:
            raise ValueError(f"No measured standard-cell area in {log}")
        areas[library] = float(area[1])
    return areas


def measure(top, defines, work_root, snapshot):
    work = work_root / top
    work.mkdir(parents=True, exist_ok=True)
    files = " ".join(f'"{path}"' for path in sorted(snapshot.glob("*.sv")))
    options = " ".join(f"-D{define}" for define in defines)
    netlist = work / "generic.json"
    rtlil = work / "generic.il"
    run(
        f'read_verilog -sv -I"{snapshot}" {options} {files}\n'
        f'hierarchy -check -top {top}\nproc\nflatten\nopt\nwreduce\n'
        f'memory -nomap\nopt_clean\ncheck -assert\n'
        f'write_json "{netlist}"\nwrite_rtlil "{rtlil}"\n',
        work / "generic.log",
    )
    module = json.loads(netlist.read_text())["modules"][top]
    cells = module["cells"]
    resources, memories = resources_for(cells)
    areas = map_area(rtlil, work)
    print(f"{top}: {areas}; {resources['inferred_memory_bits']} inferred memory bits", flush=True)
    return {
        "generic_cells": dict(sorted(Counter(cell["type"] for cell in cells.values()).items())),
        "resources": resources,
        "memories": memories,
        "standard_cell_area": areas,
        "port_widths": {name: len(port["bits"]) for name, port in module["ports"].items()},
    }


def aggregate(stages, weights):
    resources = {key: sum(stage["resources"][key] for stage in stages) for key in RESOURCE_KEYS}
    areas = {
        library: round(sum(stage["standard_cell_area"][library] for stage in stages), 4)
        for library in LIBRARIES
    }
    operator_area = {
        library: round(
            (resources["add_bits"] + resources["compare_bits"]) * units["add"]["area_per_unit"]
            + resources["mul_operand_products"] * units["mul"]["area_per_unit"]
            + resources["register_bits"] * units["reg"]["area_per_unit"],
            4,
        )
        for library, units in weights.items()
    }
    return {"resources": resources, "standard_cell_area": areas, "operator_area_estimate": operator_area}


def external_memories(manifest, ports):
    memories = []
    for entry in manifest["external_memories"]:
        memory = entry.copy()
        if "width_from_ports" in memory:
            memory["width"] = sum(ports[name] for name in memory.pop("width_from_ports"))
        memory["bits"] = memory["width"] * memory["depth"]
        memories.append(memory)
    return memories


def build(name, defines, top, jobs, output):
    work_root = ROOT / "results/hardware/mapping" / name
    snapshot = work_root / "rtl"
    snapshot.mkdir(parents=True, exist_ok=True)
    source_hashes = {}
    for path in sorted(RTL.glob("*.sv*")):
        source = path.read_bytes()
        source_hashes[path.name] = sha256(source).hexdigest()
        (snapshot / path.name).write_bytes(source)
    weights = json.loads(WEIGHTS.read_text())
    manifest = json.loads((COST_DIR / "groups.json").read_text())
    definitions = manifest["groups"] if top is None else {top: [top]}
    tops = sorted({module for modules in definitions.values() for module in modules})
    with ThreadPoolExecutor(max_workers=jobs) as pool:
        runs = {
            module: pool.submit(measure, module, defines, work_root, snapshot)
            for module in tops
        }
        stages = {module: run.result() for module, run in runs.items()}

    groups = {
        group: {"tops": modules, **aggregate([stages[module] for module in modules], weights)}
        for group, modules in definitions.items()
    }
    report = {
        "name": name,
        "defines": defines,
        "tool": subprocess.check_output(["yosys", "-V"], text=True).strip(),
        "liberties": {
            name: {"path": path, "sha256": sha256(Path(path).read_bytes()).hexdigest()}
            for name, path in LIBRARIES.items()
        },
        "rtl_sha256": source_hashes,
        "operator_weights": weights,
        "measurement": {
            "standard_cell_area": "Liberty area after dfflibmap and ABC, excluding RAM and ROM",
            "operator_area_estimate": "Standalone operator weights applied to reduced add, compare, multiply and register widths",
            "register_bits": "Flip-flop bits after merging eligible registered memory ports",
            "inferred_memory_bits": "Capacity of inferred memories with their topology reported per module",
        },
        "groups": groups,
        "modules": stages,
    }
    if top is None:
        aggregate_tops = [module for group in manifest["aggregate"] for module in definitions[group]]
        total = aggregate([stages[module] for module in aggregate_tops], weights)
        external = external_memories(manifest, stages["cdma_receiver"]["port_widths"])
        report["aggregate"] = {
            "tops": aggregate_tops,
            **total,
            "external_memories": external,
            "external_memory_bits": sum(memory["bits"] for memory in external),
        }
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_text(json.dumps(report, indent=2) + "\n")
    print(output, flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("top", nargs="?", help="measure one module instead of the complete manifest")
    parser.add_argument("--name", default="baseline", help="mapping log directory name")
    parser.add_argument("--output", type=Path, help="JSON report path")
    parser.add_argument("--jobs", type=int, default=2, help="concurrent synthesis jobs")
    parser.add_argument("-D", action="append", default=[], metavar="NAME[=INTEGER]")
    args = parser.parse_args()
    if not re.fullmatch("[A-Za-z0-9_-]+", args.name) or args.jobs < 1:
        parser.error("choose a simple mapping name and a positive job count")
    if args.top and not re.fullmatch("[A-Za-z_]\\w*", args.top):
        parser.error("invalid Verilog top module name")
    if any(not re.fullmatch(r"[A-Za-z_]\w*(?:=-?\d+)?", define) for define in args.D):
        parser.error("each -D is a macro name with an optional integer value")
    output = args.output
    if output is None:
        if args.name == "baseline" and args.top is None and not args.D:
            output = BASELINE
        else:
            suffix = args.top or "resources"
            output = ROOT / "results/hardware/mapping" / args.name / f"{suffix}.json"
    build(args.name, args.D, args.top, args.jobs, output)


if __name__ == "__main__":
    main()
