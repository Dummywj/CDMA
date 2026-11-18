"""Extract process-specific operator weights from the locally mapped cells."""
import json
from pathlib import Path
import re
import subprocess

ROOT = Path(__file__).resolve().parents[2]
LIBRARIES = {
    "sky130": "/usr/local/share/yosys/liberty/sky130_fd_sc_hd/sky130_fd_sc_hd__tt_025C_1v80.lib",
    "nangate45": "/usr/local/share/yosys/liberty/nangate45/NangateOpenCellLibrary_typical.lib",
}
OPERATORS = {"add": 12, "mul": 9 * 11, "reg": 16}


def calibrate():
    result = {}
    for library, path in LIBRARIES.items():
        result[library] = {}
        for op, units in OPERATORS.items():
            top = f"cost_{op}"
            script = (
                f"read_verilog {ROOT}/hardware/cost/operators.v; synth -top {top} -noabc; "
                f"dfflibmap -liberty {path}; abc -fast -liberty {path}; stat -liberty {path}"
            )
            log = subprocess.check_output(["yosys", "-p", script], text=True)
            if "Area for cell type" in log:
                raise ValueError(f"Unmapped operator on {library}: {top}")
            match = re.search(r"Chip area for module [^:]+:\s*([\d.]+)", log)
            area = float(match[1])
            result[library][op] = {"area": area, "units": units, "area_per_unit": area / units}
    return result


if __name__ == "__main__":
    output = ROOT / "hardware/results/stage1/operator_weights.json"
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_text(json.dumps(calibrate(), indent=2) + "\n")
