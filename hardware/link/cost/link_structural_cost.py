#!/usr/bin/env python3
"""Device-level structural sky130 area cost function for the streaming CDMA receiver (Rev 3).

Callable from Python (`from link_structural_cost import estimate_structural_area`) or CLI:
    python3 hardware/link/cost/link_structural_cost.py hardware/link/widths/wide_f1.json

Returns:
  - logic_area, inferred_mem_bits, storage_area, total_area (um^2)
  - per_module (with per-device-class sub-breakdown)
  - per_device_class (adder, multiplier, squarer, const_mul, comparator, quantiser,
                      mux, ff, storage, control)
  - per_node (logic, storage, and total area attributed to each width-table node)
  - node_sensitivity (dArea/dW and dArea/dF per bit for every node and vit.* param)
"""
import argparse
import json
from pathlib import Path
import sys

COST_DIR = Path(__file__).resolve().parent
STRUCTURAL_MODEL_JSON = COST_DIR / "structural_area_model.json"

if str(COST_DIR) not in sys.path:
    sys.path.insert(0, str(COST_DIR))
from structural_inventory import (  # noqa: E402
    evaluate_structural,
    node_sensitivities,
)


def estimate_structural_area(
    width_table: dict | str | Path,
    model_path: Path = STRUCTURAL_MODEL_JSON,
    include_sensitivity: bool = True,
) -> dict:
    """Evaluate device-level sky130 area for a width table (JSON path or dict)."""
    if isinstance(width_table, (str, Path)):
        cfg = json.loads(Path(width_table).read_text())
    else:
        cfg = width_table

    model = json.loads(Path(model_path).read_text())
    uc_wrap = {"unit_costs": model["unit_costs"]}
    ctrls = model["control_constants_um2"]
    scales = model["class_scales"]

    res = evaluate_structural(
        cfg,
        uc_wrap,
        control_consts=ctrls,
        class_scales=scales,
        include_dead_top_outputs=False,
    )
    res["storage_um2_per_bit"] = float(model["unit_costs"]["storage"]["coeffs"][0])
    res["model_version"] = model.get("version", "rev3_structural_v1")
    if include_sensitivity:
        res["node_sensitivity"] = node_sensitivities(
            cfg,
            uc_wrap,
            control_consts=ctrls,
            class_scales=scales,
        )
    return res


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("width_json", type=Path)
    parser.add_argument("--no-sensitivity", action="store_true")
    args = parser.parse_args()
    res = estimate_structural_area(args.width_json, include_sensitivity=not args.no_sensitivity)
    print(json.dumps(res, indent=2))


if __name__ == "__main__":
    main()
