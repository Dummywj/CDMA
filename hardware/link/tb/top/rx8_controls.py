"""Prepare area controls, leaving all production files untouched."""
import json
from pathlib import Path
import shutil

from regression import LINK, ROOT, RTL


def controls(work: Path):
    table = json.loads((LINK / "widths/final_rx8.json").read_text())
    for key in ("lowRateFiveEighths", "lowRateDepth"):
        del table["receiver"][key]
    (work / "rx8_base.json").write_text(json.dumps(table, indent=2) + "\n")
    copy = work / "no_pipe_rtl"
    shutil.copytree(RTL, copy)
    mrc = copy / "rx_mrc_deint.sv"
    source = mrc.read_text()
    begin = source.index("`ifdef LOW_RATE_FIVE_EIGHTHS", source.index("logic advance;"))
    base = source.index("`else", begin) + len("`else\n")
    end = source.index("`endif", base)
    source = source[:begin] + source[base:end] + source[end+len("`endif\n"):]
    source = source.replace("sum_q9, held_q9, mix_q10", "sum_q9, mix_q10")
    source = source.replace("    logic held_valid, bypass;\n", "")
    source = source.replace("held_q9", "sum_q9")
    assert "assign mix_q10 = sum_q9 + (sum_q9 >>> 2);" in source
    mrc.write_text(source)


if __name__ == "__main__":
    controls(ROOT / "results/link-rx8")
