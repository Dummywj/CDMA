#!/usr/bin/env python3
"""Build the optional FIR MEX under results and compare it against native MATLAB."""
from pathlib import Path
import subprocess
import sys

from extreme_eval import HERE, OUT, logged, slot
from prepare_instrument import insert

EXTREME_MEX = OUT / "extreme_mex"
PILOT_FAST = OUT / "pilot_fast"
ACCELERATED = OUT / "accelerated"
FIR = Path("matlab/link_fx/link_fx_fir.m")
STREAMING = Path("matlab/link_fx/link_fx_run.m")
PILOT = Path("matlab/link_fx/link_fx_pilot_ma.m")
FIR_FAST_PATH = """if strcmp(name, 'mf') && fi.W <= 10 && fh.W <= 20 && fp.W <= 32 && fa.W <= 32 ...
        && abs(fp.F - fi.F - fh.F) <= 20 && abs(fa.F - fp.F) <= 20 ...
        && ~fx_strict() && ~fx_trace('enabled') ...
        && all(cellfun(@(f) f.signed && strcmp(f.round, 'round') && strcmp(f.overflow, 'sat'), ...
        {fi, fh, fp, fa})) && isreal(h)
    fmts = [fi.W, fi.F; fh.W, fh.F; fp.W, fp.F; fa.W, fa.F];
    q = extreme_fir(xExtQ, h.q, fmts.');
    y = double(fx_quant(fx_value(q, fa), fo, [name '.out']));
    state = fx_value(xExtQ(end - (L - 1) + 1 : end), fi, max(state.bound, xFx.bound));
    return
end"""


def prepare_capture():
    line = "function out = link_fx_run(cfg)"
    capture = STREAMING.read_text().replace(line, "function out = link_fx_extreme_capture(cfg)", 1)
    capture = insert(capture, "    txBitsMeasStore = zeros(nBits, cfg.measureFrames);",
                     "    decodeActive = false(1, cfg.measureFrames);")
    capture = insert(capture, "                softAllStore(:, mIdx) = softComb;",
                     "                decodeActive(mIdx) = any(actFrame(:));")
    capture = insert(capture, "    out.softAllStore = softAllStore;",
                     "    out.decodeActive = decodeActive;")
    (EXTREME_MEX / "link_fx_extreme_capture.m").write_text(capture)


def prepare_pilot():
    PILOT_FAST.mkdir(parents=True, exist_ok=True)
    pilot = insert(PILOT.read_text(), "    outList = complex(zeros(nIn, maxF));\n    accOutQ",
                   """    % Match signed fixed-point add/sub on the accumulator's grid.
    delta = fAcc.F - fSym.F;
    fastClip = ~cfg.recordRanges && ~fx_strict() && ~fx_trace('enabled') ...
        && abs(delta) <= 16 && fSym.W <= 20 && fAcc.W <= 32 && fAcc.signed ...
        && strcmp(fAcc.round, 'round') && strcmp(fAcc.overflow, 'sat');
    scale = 2^delta;
    low = -2^(fAcc.W - 1);
    high = -low - 1;""")
    for operation, source, target in (
        ("fx_sub", "-yOutQ", "maState.accActiveQ(f)"),
        ("fx_add", "yCurQ", "maState.accActiveQ(f)"),
        ("fx_add", "yCurQ", "maState.accNextQ(f)"),
    ):
        tail = ("\n                    aFx = fx_sub(" if operation == "fx_sub"
                else "\n                        yCur = fx_value(yCurQ, fSym, yInFx.bound);\n"
                     + ("                        aFx = fx_add(" if "Active" in target
                        else "                        nFx = fx_add("))
        indent = " " * (16 if operation == "fx_sub" else 20)
        anchor = indent + "else" + tail
        pilot = insert(pilot, anchor, indent + "elseif fastClip\n"
                       + indent + f"    {target} = extreme_clip_add({target}, {source}, scale, low, high);")
    pilot += """

function q = extreme_clip_add(acc, sym, scale, low, high)
% The accumulator is integral. Round the signed term before adding it.
re = min(max(real(acc) + floor(real(sym) * scale + 0.5), low), high);
im = min(max(imag(acc) + floor(imag(sym) * scale + 0.5), low), high);
q = complex(re, im);
end
"""
    marker = PILOT_FAST / "verified"
    marker.unlink(missing_ok=True)
    (PILOT_FAST / PILOT.name).write_text(pilot)
    batch = f"addpath('{HERE}'); verify_extreme_pilot('{PILOT_FAST}')"
    logged(["matlab", "-singleCompThread", "-batch", batch], PILOT_FAST / "verify.log")
    marker.touch()


def prepare():
    if not list(ACCELERATED.glob("heuristic_kernels.mex*")):
        with slot():
            subprocess.run([sys.executable, HERE / "prepare_acceleration.py"], check=True)
    EXTREME_MEX.mkdir(parents=True, exist_ok=True)
    wrapper = insert(FIR.read_text(), "% General integer tap-by-tap accumulation", FIR_FAST_PATH)
    # Verification adds the wrapper directory explicitly. Enable it by writing
    # the marker only after the native comparison succeeds.
    marker = EXTREME_MEX / "verified"
    marker.unlink(missing_ok=True)
    (EXTREME_MEX / "link_fx_fir.m").write_text(wrapper)
    prepare_capture()
    batch = (f"addpath('{HERE}'); mex('-R2018a','-O','-outdir','{EXTREME_MEX}',"
             f"'{HERE / 'extreme_fir.cpp'}'); verify_extreme_fir('{EXTREME_MEX}')")
    logged(["matlab", "-singleCompThread", "-batch", batch], EXTREME_MEX / "verify.log")
    marker.touch()
    prepare_pilot()


if __name__ == "__main__":
    prepare()
