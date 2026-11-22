#!/usr/bin/env python3
"""Compare MATLAB and Python noise-model outputs and benchmark warmed calls."""
import json
import subprocess
import time
from copy import deepcopy
from pathlib import Path

from gen_n5_jobs import BOLD, SEARCH_INTEGER, bold_table, search_table
from link_noise_model import evaluate_noise_model

ROOT = Path(__file__).resolve().parents[3]


def compare(python, matlab, path):
    if isinstance(python, dict):
        assert {key.replace(".", "_") for key in python} == matlab.keys(), path
        return max((compare(value, matlab[key.replace(".", "_")], f"{path}.{key}")
                    for key, value in python.items()), default=0.0)
    if isinstance(python, (float, int)) and not isinstance(python, bool):
        difference = abs(python - matlab)
        assert difference <= 1e-5 + 1e-12, (path, python, matlab)
        return difference
    assert python == matlab, (path, python, matlab)
    return 0.0


def feasibility_cases():
    """Adversarial formats and legal clipping controls."""
    yield "agc_threshold_clipping", {
        "agc": {"targetPower": 8}, "vit": {"shift": 9},
        "nodes": dict.fromkeys(("agc.acc", "agc.threshLo", "agc.threshHi"), [14, 1]),
    }, ("outside_validated_range:agc.targetPower", "static_saturation:agc.threshLo",
        "static_saturation:agc.threshHi", "agc_thresholds_collapsed",
        "agc_threshold_unreachable:agc.acc")
    yield "agc_acc_unreachable", {"agc": {"targetPower": 8}, "nodes": {
        "agc.acc": [14, 1], "agc.threshLo": [24, 1], "agc.threshHi": [24, 1],
    }}, ("agc_threshold_unreachable:agc.acc",)
    yield "agc_acc_step", {"nodes": {
        "agc.acc": [14, 1], "agc.threshLo": [14, 1], "agc.threshHi": [14, 1],
    }}, ()
    high_at_rail = (2047 / 2) / (1024 * 10**(0.5 / 20))
    yield "agc_acc_equal_to_high", {"agc": {"targetPower": high_at_rail}, "nodes": {
        "agc.acc": [12, 1], "agc.threshLo": [24, 1], "agc.threshHi": [24, 1],
    }}, ("agc_threshold_unreachable:agc.acc",)
    yield "agc_square_equal_to_high", {"agc": {"targetPower": high_at_rail},
                                       "nodes": {"agc.sq": [12, 1]}}, (
        "agc_threshold_unreachable:agc.sq",)
    detector_tie = 31.75**2 / (1024 * 10**(0.5 / 20))
    yield "agc_detector_equal_to_high", {"agc": {"targetPower": detector_tie},
                                          "nodes": {"agc.detector": [8, 2]}}, (
        "agc_threshold_unreachable:agc.detector",)
    yield "agc_all_rails_above_high", {"agc": {"targetPower": 0.75}, "nodes": {
        "agc.detector": [8, 2], "agc.sq": [12, 1], "agc.acc": [12, 1],
        "agc.threshLo": [12, 1], "agc.threshHi": [12, 1],
    }}, ()
    yield "agc_detector_unreachable", {"nodes": {"agc.detector": [4, 4]}}, (
        "agc_threshold_unreachable:agc.detector",)
    yield "agc_square_unreachable", {"nodes": {"agc.sq": [3, 3]}}, (
        "agc_threshold_unreachable:agc.sq",)
    yield "adc_unreachable", {"nodes": {"adc.out": [2, 3]}}, (
        "outside_validated_range:adc.out", "adc.out: targetPower exceeds ADC full-scale capacity")
    yield "search_acc_saturation", {"nodes": {"search.instEnergy": [11, 5]}}, (
        "outside_validated_range:search.saturation",)
    yield "search_awgn_qs_saturation", {"nodes": {"search.instEnergy": [13, 5]},
                                       "agc": {"targetPower": 2}}, (
        "outside_validated_range:search.saturation",)
    yield "search_beyond_measured", {"nodes": {"search.instEnergy": [22, 22]}}, (
        "outside_validated_range:search.instEnergy", "outside_validated_range:search.saturation")
    yield "agc_binary_point", {"nodes": {"agc.threshLo": [49, 21]}}, (
        "hardware_mismatch:agc.threshold_binary_point",)
    yield "agc_unrepresented_settings", {"agc": {"blockSamples": 1000, "maxGainDb": 64}}, (
        "outside_validated_range:agc.blockSamples", "outside_validated_range:agc.maxGainDb")
    yield "mf_tap_clipping", {"nodes": {"mf.coef": [2, 3]}}, ("static_saturation:mf.coef",)
    yield "pilot_coef_clipping", {"nodes": {"pilot.scaleCoef": [2, 3]}}, (
        "static_saturation:pilot.scaleCoef",)
    yield "rake_low_rate_coef_clipping", {"nodes": {"rake.scaleCoef": [5, 4]}}, (
        "static_saturation:rake.scaleCoef",)
    yield "rake_rep_invalid", {"nodes": {"rake.repAcc": [1, 0]}}, (
        "rate_only_precision:rake.repAcc", "rate_only_headroom:rake.repAcc")
    yield "rake_rep_fraction", {"nodes": {"rake.repAcc": [50, 21]}}, ("rate_only_precision:rake.repAcc",)
    yield "rake_rep_headroom", {"nodes": {"rake.repAcc": [24, 22]}}, (
        "rate_only_headroom:rake.repAcc",)
    yield "rake_soft_low_rate_headroom", {"nodes": {"rake.soft": [23, 22]}}, ()
    yield "pilot_deep_dead_zone", {"nodes": {"pilot.sym": [38, 1]}}, ("pilot_dead_zone:pilot.sym",)
    yield "negative_width", {"nodes": {"mf.input": [-1, 0]}}, ("invalid_width:mf.input",)
    yield "negative_fraction", {"nodes": {"mf.input": [10, -1]}}, ("invalid_width:mf.input",)
    yield "overwide_format", {"nodes": {"mf.input": [54, 53]}}, ("invalid_width:mf.input",)
    yield "fractional_width", {"nodes": {"mf.input": [11.5, 2]}}, ("invalid_width:mf.input",)
    yield "vit_shift_unsupported", {"vit": {"shift": 53}}, (
        "invalid_config:vit.shift", "outside_validated_range:vit.shift")
    yield "vit_unmeasured", {"vit": {"q": 2, "shift": 13, "metricWidth": 21, "branchWidth": 15, "depth": 24}}, (
        "outside_validated_range:vit.q", "outside_validated_range:vit.shift",
        "outside_validated_range:vit.metricWidth", "outside_validated_range:vit.branchWidth",
        "outside_validated_range:vit.depth")
    yield "vit_unsupported_controls", {"vit": {"scale": 2, "normalization": "modulo"}}, (
        "outside_validated_range:vit.scale", "outside_validated_range:vit.normalization")
    yield "fractional_only_datapath", {"nodes": {"pilot.hHat": [16, 16]}}, ()
    yield "fractional_only_datapath_clipping", {"nodes": {"pilot.hHat": [15, 16]}}, ()
    yield "datapath_beyond_measured", {"nodes": {"pilot.hHat": [14, 16]}}, (
        "outside_validated_range:saturation:qs_2_7:pilot.hHat",)
    yield "rate_rep_exact", {"nodes": {"rake.repAcc": [21, 22], "rake.soft": [21, 22]}}, ()


def main():
    widths = ROOT / "hardware/link/widths"
    noise = ROOT / "hardware/link/noise"
    results = ROOT / "results/link-noise"
    results.mkdir(parents=True, exist_ok=True)
    tables = [widths / "wide_f1.json"]
    tables += sorted((noise / "tables").glob("add_*.json"))[:5]
    tables += sorted((widths / "holdout").glob("holdout_*.json"))[:5]
    tables += sorted((noise / "tables").glob("n3_add_*.json"))
    tables += sorted((results / "n3/tables").glob("n3_pilot_f[12]_qs_2_7.json"))
    tables += sorted((results / "n3/tables").glob("n3_pair_*.json"))
    configs = {path.stem: json.loads(path.read_text()) for path in tables}
    wide = configs["wide_f1"]
    for index in range(1, len(SEARCH_INTEGER) + 1):
        table = search_table(wide, index)
        configs[table["name"]] = table
    for index in range(1, len(BOLD) + 1):
        table = bold_table(index)
        configs[table["name"]] = table
    for q, shift, widths in ((4, 8, (5, 6)), (4, 9, (6, 7)), (5, 8, (6, 7)), (5, 6, (9, 10))):
        for width in widths:
            name = f"metric_q{q}_s{shift}_w{width}"
            vit = dict(wide["vit"], q=q, shift=shift, branchWidth=q + 1, metricWidth=width)
            configs[name] = dict(wide, name=name, vit=vit)
    benchmark_names = list(configs)
    expected = {}
    for name, changes, reasons in feasibility_cases():
        config = deepcopy(wide)
        config["name"] = name
        for section, updates in changes.items():
            config[section].update(updates)
        configs[name] = config
        expected[name] = reasons
    py_out = {name: evaluate_noise_model(config) for name, config in configs.items()}
    for name, reasons in expected.items():
        result = py_out[name]
        assert result["feasible"] == (not reasons), (name, result["warnings"])
        assert set(reasons) <= set(result["warnings"]), (name, reasons, result["warnings"])
        if reasons:
            assert any(not s["feasible"] for s in result["scenarios"].values()), name
    assert py_out["wide_f1"]["feasible"]
    for index in range(1, len(SEARCH_INTEGER) + 1):
        name = f"n5_search_{index:02d}"
        result = py_out[name]
        assert result["feasible"] == (index not in (2, 3)), (name, result["warnings"])
    qs_lock = py_out["n5_search_05"]["scenarios"]["qs_2_7"]["per_node_db"]["search.lock"]
    assert qs_lock > 0.0
    for index in range(1, len(BOLD) + 1):
        name = f"n5_bold_{index:02d}"
        assert py_out[name]["feasible"], (name, py_out[name]["warnings"])
    repetitions = 10
    t0 = time.perf_counter()
    for _ in range(repetitions):
        for name in benchmark_names:
            evaluate_noise_model(configs[name])
    py_ms = (time.perf_counter() - t0) / (repetitions * len(benchmark_names)) * 1000.0

    matlab_input = results / "parity_configs.json"
    matlab_input.write_text(json.dumps(configs))
    matlab_out = results / "parity_ml.json"
    ml_code = (
        f"addpath('{noise}');"
        f"cfgs=jsondecode(fileread('{matlab_input}')); names=fieldnames(cfgs);"
        "cfg=struct2cell(cfgs); out=struct();"
        "for k=1:numel(cfg), out.(names{k})=link_noise_model(cfg{k}); end;"
        f"nBench={len(benchmark_names)};"
        f"tic; for i=1:{repetitions}, for k=1:nBench, link_noise_model(cfg{{k}}); end; end;"
        f"dt=toc/({repetitions}*nBench)*1000;"
        "res=struct('tables',out,'ms_per_call',dt);"
        f"fid=fopen('{matlab_out}','w'); fwrite(fid,jsonencode(res)); fclose(fid);"
    )
    subprocess.run(["matlab", "-singleCompThread", "-batch", ml_code], check=True)
    ml_res = json.loads(matlab_out.read_text())
    ml_ms = float(ml_res["ms_per_call"])
    max_diff = compare(py_out, ml_res["tables"], "tables")
    print(f"Parity check on {len(configs)} tables: maximum numeric difference = {max_diff:.8f}")
    print(f"Checked {len(expected)} feasibility regressions")
    print(f"Runtime: Python = {py_ms:.3f} ms/call, MATLAB = {ml_ms:.3f} ms/call (budget <= 10 ms)")
    assert max(py_ms, ml_ms) <= 10.0


if __name__ == "__main__":
    main()
