#!/usr/bin/env python3
"""Yosys + sky130 synthesis wrapper for hardware/link/rtl/ modules.

Uses an isolated private working directory per run so link_width_pkg.svh in the
shared worktree is never modified. Reports:
  - logic_area: sky130 standard-cell area (um^2) after dfflibmap + abc (excluding $mem_v2)
  - inferred_mem_bits: total bits of $mem_v2 memories preserved by `memory -nomap`
  - memories: list of inferred memory topologies (depth, width, bits)
  - cell_counts: pre-mapping generic cell counts ($mul, $add, $sub, $dff, etc.)
"""
import argparse
from collections import Counter
import json
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[3]
RTL_DIR = ROOT / "hardware/link/rtl"
SCRIPTS_DIR = ROOT / "hardware/link/scripts"
SKY130_LIB = Path("/usr/local/share/yosys/liberty/sky130_fd_sc_hd/sky130_fd_sc_hd__tt_025C_1v80.lib")

sys.path.insert(0, str(SCRIPTS_DIR))
from gen_width_pkg import generate_svh  # noqa: E402

MODULE_FILES = {
    "rx_pn_gen":    ["rx_pn_gen.sv"],
    "rx_agc":       ["fx_primitives.sv", "rx_agc.sv"],
    "rx_mf":        ["fx_primitives.sv", "rx_mf.sv"],
    "rx_delay_buf": ["rx_delay_buf.sv"],
    "rx_searcher":  ["fx_primitives.sv", "rx_searcher.sv"],
    "rx_fingers":   ["fx_primitives.sv", "rx_fingers.sv"],
    "rx_pilot_ma":  ["fx_primitives.sv", "rx_pilot_ma.sv"],
    "rx_mrc_deint": ["fx_primitives.sv", "rx_mrc_deint.sv"],
    "rx_viterbi":   ["rx_viterbi.sv"],
    "rx_top": [
        "fx_primitives.sv", "rx_pn_gen.sv", "rx_agc.sv", "rx_mf.sv",
        "rx_delay_buf.sv", "rx_searcher.sv", "rx_fingers.sv",
        "rx_pilot_ma.sv", "rx_mrc_deint.sv", "rx_viterbi.sv", "rx_top.sv",
    ],
}


def _parse_params(cell: dict) -> dict:
    out = {}
    for k, v in cell.get("parameters", {}).items():
        if isinstance(v, str) and re.fullmatch(r"[01]+", v):
            out[k] = int(v, 2)
    return out


def _extract_resources(cells: dict) -> tuple[dict, list[dict]]:
    res = {
        "mul_count": 0,
        "mul_bit_products": 0,
        "add_sub_bits": 0,
        "cmp_bits": 0,
        "reg_bits": 0,
        "inferred_mem_bits": 0,
    }
    memories = []
    for name, cell in sorted(cells.items()):
        ctype = cell["type"]
        p = _parse_params(cell)
        if ctype == "$mul":
            res["mul_count"] += 1
            res["mul_bit_products"] += p.get("A_WIDTH", 0) * p.get("B_WIDTH", 0)
        elif ctype in {"$add", "$sub", "$neg"}:
            res["add_sub_bits"] += max(p.get("A_WIDTH", 0), p.get("B_WIDTH", 0))
        elif ctype in {"$lt", "$le", "$gt", "$ge"}:
            res["cmp_bits"] += max(p.get("A_WIDTH", 0), p.get("B_WIDTH", 0))
        elif "dff" in ctype:
            res["reg_bits"] += p.get("WIDTH", 0)
        elif ctype == "$mem_v2":
            bits = p.get("WIDTH", 0) * p.get("SIZE", 0)
            res["inferred_mem_bits"] += bits
            memories.append({
                "name": name,
                "depth": p.get("SIZE", 0),
                "width": p.get("WIDTH", 0),
                "bits": bits,
            })
    return res, memories


def synth_module(module: str, width_cfg: dict, work_dir: Path | None = None,
                 map_memories: bool = False) -> dict:
    """Synthesise one module with Yosys + sky130 and return area & resource metrics."""
    if module not in MODULE_FILES:
        raise ValueError(f"Unknown module: {module}")

    tmp_ctx = None
    if work_dir is None:
        tmp_ctx = tempfile.TemporaryDirectory(prefix=f"yosys_{module}_")
        work = Path(tmp_ctx.name)
    else:
        work = Path(work_dir)
        work.mkdir(parents=True, exist_ok=True)

    try:
        # Write private width header and copy fx_primitives.sv + target module sources
        # (rewriting always_comb -> always @* for Yosys 0.33 compatibility).
        (work / "link_width_pkg.svh").write_text(generate_svh(width_cfg))
        fx_src = RTL_DIR / "fx_primitives.sv"
        (work / "fx_primitives.sv").write_text(
            re.sub(r"\balways_comb\b", "always @*", fx_src.read_text())
        )
        sv_paths = []
        for fname in MODULE_FILES[module]:
            if fname == "fx_primitives.sv":
                sv_paths.append(work / "fx_primitives.sv")
                continue
            src = RTL_DIR / fname
            dst = work / fname
            text = src.read_text()
            text = re.sub(r"\balways_comb\b", "always @*", text)
            dst.write_text(text)
            sv_paths.append(dst)

        read_cmds = "\n".join(
            f'read_verilog -sv -I"{work}" "{p}"' for p in sv_paths
        )
        netlist_json = work / "generic.json"
        mem_cmd = "memory" if map_memories else "memory -nomap"
        ys_script = f"""{read_cmds}
hierarchy -check -top {module}
proc
flatten
opt
wreduce
{mem_cmd}
opt_clean
write_json "{netlist_json}"
techmap
opt
dfflibmap -liberty "{SKY130_LIB}"
abc -fast -liberty "{SKY130_LIB}"
opt_clean
stat -liberty "{SKY130_LIB}"
"""
        ys_path = work / "synth.ys"
        ys_path.write_text(ys_script)
        proc = subprocess.run(
            ["yosys", "-s", str(ys_path)],
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
        )
        log = proc.stdout
        if proc.returncode != 0:
            err_lines = [ln for ln in log.splitlines() if "ERROR" in ln]
            detail = err_lines[-1] if err_lines else f"exit {proc.returncode}"
            raise RuntimeError(f"Yosys failed for {module}: {detail}\n" + "\n".join(log.splitlines()[-20:]))

        area_matches = re.findall(r"Chip area for module [^:]+:\s*([\d.]+)", log)
        if not area_matches:
            raise RuntimeError(f"No Chip area reported for {module}")
        logic_area = float(area_matches[-1])

        unknown = set(re.findall(r"Area for cell type (\S+) is unknown!", log))
        if unknown - {"$mem_v2"}:
            raise RuntimeError(f"Unexpected unmapped cell types in {module}: {sorted(unknown)}")

        cells = json.loads(netlist_json.read_text())["modules"][module]["cells"]
        resources, memories = _extract_resources(cells)
        return {
            "module": module,
            "width_name": width_cfg.get("name", "custom"),
            "logic_area": logic_area,
            "resources": resources,
            "memories": memories,
        }
    finally:
        if tmp_ctx is not None:
            tmp_ctx.cleanup()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("module", choices=sorted(MODULE_FILES.keys()))
    parser.add_argument("width_json", type=Path)
    parser.add_argument("--map-memories", action="store_true")
    args = parser.parse_args()

    wcfg = json.loads(args.width_json.read_text())
    res = synth_module(args.module, wcfg, map_memories=args.map_memories)
    print(json.dumps(res, indent=2))


if __name__ == "__main__":
    main()
