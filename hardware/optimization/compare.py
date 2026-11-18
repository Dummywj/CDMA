"""Replay independent solutions, verify constraints and map each distinct RTL preset."""
import argparse
import json
import math
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[2]
RESULTS = ROOT / "hardware/results/width-search"
MODEL = ROOT / "hardware/results/stage1/search_model.json"
METHODS = ("enum", "binary", "greedy")


def defines(levels):
    tx, adc, mf, search, pilot, rake, q = levels
    soft_f = 8 if q >= 8 else 6 if q >= 7 else 4
    return {
        "CDMA_TX_DROP": 6-tx, "CDMA_ADC_DROP": 2-adc, "CDMA_MF_DROP": 4-mf,
        "CDMA_SEARCH_DROP": 3-search, "CDMA_PILOT_DROP": 4-pilot,
        "CDMA_RAKE_DROP": 4-rake, "CDMA_SOFT_F": soft_f, "CDMA_VITERBI_Q": q,
        "CDMA_VITERBI_ACS_W": q+5,
    }


def replay(method, model, temp):
    output = temp / f"{method}.json"
    subprocess.run([sys.executable, Path(__file__).parent / method / "solve.py", MODEL, output], check=True)
    result = json.loads(output.read_text())
    if result != json.loads((RESULTS / method / "result.json").read_text()):
        raise ValueError(f"{method} differs from the saved result")
    stages = model["stage_order"]
    choices = [next(option for option in model["options"][stage] if option["level"] == level)
               for stage,level in zip(stages,result["levels"],strict=True)]
    for channel in ("C","D"):
        ratio = sum(choice["noise_ratio"][channel] for choice in choices)
        loss = 10*math.log10(1+ratio)
        if loss > model["budget_db"] or not math.isclose(loss,result["loss_db"][channel]):
            raise ValueError(f"{method} fails {channel} noise validation")
    predicted = model["baseline_cost"] - sum(choice["saving"] for choice in choices)
    if not math.isclose(predicted,result["cost"]):
        raise ValueError(f"{method} cost differs")
    return tuple(result["levels"])


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--map", action="store_true", help="also repeat the stage mappings")
    args = parser.parse_args()
    model = json.loads(MODEL.read_text())
    with TemporaryDirectory() as directory:
        presets = {}
        for method in METHODS:
            levels = replay(method, model, Path(directory))
            presets.setdefault(levels, []).append(method)
    for levels, methods in presets.items():
        name = "selected" if len(presets)==1 else "-".join(methods)
        overrides = [f"{key}={value}" for key,value in defines(levels).items()]
        if name=="selected":
            saved = (Path(__file__).parent/"selected_defines.txt").read_text().split()
            if overrides != saved:
                raise ValueError("The stored RTL defines differ from the search output")
        print(f"{', '.join(methods)}: {levels}",flush=True)
        if args.map:
            subprocess.run([sys.executable,ROOT/"hardware/cost/measure.py","--name",name,
                            "--output",RESULTS/name/"resources.json",*["-D"+s for s in overrides]],check=True)
