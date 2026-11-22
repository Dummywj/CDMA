#!/usr/bin/env python3
"""Generate reproducible, independent narrow formats for the RAKE boundary test."""
import json
from pathlib import Path
import random
import sys


def main():
    baseline, output = map(Path, sys.argv[1:])
    rng = random.Random(76403)
    for index in range(5):
        table = json.loads(baseline.read_text())
        table["name"] = f"rake_narrow_{index + 1}"
        for node in table["nodes"]:
            if node != "mf.out" and not node.startswith(("finger.", "pilot.", "rake.")):
                continue
            if node.endswith("scaleCoef"):
                integer_bits = rng.randint(2, 3)
            elif node in ("pilot.acc", "pilot.maAcc", "rake.acc"):
                # A narrow accumulator forces saturation during the QS case.
                integer_bits = rng.randint(3, 5) if index == 0 else rng.randint(6, 9)
            elif node in ("mf.out", "finger.input", "finger.despread"):
                integer_bits = rng.randint(3, 5)
            else:
                integer_bits = rng.randint(2, 4)
            fractional_bits = rng.randint(5, 12)
            table["nodes"][node] = [integer_bits + fractional_bits, fractional_bits]
        (output / f"{table['name']}.json").write_text(json.dumps(table, indent=2) + "\n")


if __name__ == "__main__":
    main()
