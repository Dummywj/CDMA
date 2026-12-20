"""Directed RX8 tests and isolated low-rate mutations. Run after export_top."""

import json
from pathlib import Path
import subprocess

from regression import LINK, ROOT, RTL, SHORT, TB

WORK = ROOT / "results/link-rx8"
OUT = WORK / "directed"


def run(name, table, top, sources, sram=False, args=(), change=None):
    directory = OUT / name
    directory.mkdir(parents=True, exist_ok=True)
    subprocess.run(["python3", LINK / "scripts/gen_width_pkg.py", LINK / f"widths/{table}.json",
                    "-o", directory / "link_width_pkg.svh"], check=True)
    paths = []
    for source in sources:
        path = RTL / (source + ".sv")
        if change and source == change[0]:
            text = path.read_text()
            assert text.count(change[1]) == 1
            path = directory / path.name
            path.write_text(text.replace(change[1], change[2]))
        paths.append(path)
    with (directory / "build.log").open("w") as stream:
        subprocess.run(["verilator", "--binary", "--timing", "--timescale", "1ns/1ns",
                        "--top-module", top, "-j", "1", "-Wno-fatal", "--Mdir", directory / "obj",
                        *(["-DLINK_SRAM22"] if sram else []), f"-I{directory}", f"-I{RTL}",
                        *paths, TB / (top + ".sv")], cwd=directory,
                       stdout=stream, stderr=subprocess.STDOUT, check=True)
    result = subprocess.run([directory / "obj" / ("V" + top), *args], cwd=directory,
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    (directory / "run.log").write_text(result.stdout)
    if change:
        assert result.returncode and change[3] in result.stdout, result.stdout
    else:
        assert result.returncode == 0 and "PASS," in result.stdout, result.stdout
    print("PASS", name, flush=True)


def rates(table):
    cfg = json.loads((LINK / f"widths/{table}.json").read_text())
    vectors = WORK / "vectors" / table
    path = OUT / (table + ".txt")
    with path.open("w") as stream:
        for rep, case in [(1, SHORT), (4, "low_2400_awgn"), (2, "low_4800_qs75"), (1, SHORT)]:
            depth = cfg["vit"]["depth"] if rep == 1 else cfg["receiver"]["lowRateDepth"]
            print(rep, depth, file=stream)
            for field, length in [("mrc", 384), ("vit", 384 // rep), ("bits", 192 // rep - 8)]:
                lines = (vectors / case / (field + ".txt")).read_text().splitlines()
                assert len(lines) >= length * 2
                print(*lines[length:2*length], sep="\n", file=stream)
    opt = dict(table=table, top="tb_rx8_rates", sources=["fx_primitives", "rx_mrc_deint", "rx_viterbi"],
               args=[f"+vectors={path}"])
    for mode in ("sram22", "dff"):
        run(table + "_" + mode, sram=mode == "sram22", **opt)
    if table == "final_rx8":
        for name, change in [
                ("no_scale", ("rx_mrc_deint", "held_q9 + (held_q9 >>> 2)", "held_q9 <<< 1",
                              "Scaled soft mismatch")),
                ("depth40", ("rx_viterbi", "8'(`VIT_LR_DEPTH)", "8'd40", "Depth mismatch")),
                ("no_mask", ("rx_viterbi", "step_idx[7:2] ^ soft_mask", "step_idx[7:2]", "Address alias"))]:
            run(name, sram=True, change=change, **opt)


if __name__ == "__main__":
    OUT.mkdir(parents=True, exist_ok=True)
    rates("final_rx8")
    rates("final_rx_lr")
    run("control", "final_rx8", "tb_rx8_control", ["fx_primitives", "rx_agc", "rx_searcher"])
