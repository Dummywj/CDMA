#!/usr/bin/env python3
"""Create local instrumented copies of MATLAB paths with hidden fast-path values."""
import json
from pathlib import Path
import shutil
import subprocess

HERE = Path("hardware/link/search/heuristic").resolve()
OUT = Path("results/link-search/heuristic/instrument").resolve()
FX = Path("matlab/fixed")
LINK = Path("matlab/link_fx")


def insert(text, anchor, extra):
    if text.count(anchor) != 1:
        raise ValueError(f"Instrumentation anchor changed: {anchor}")
    return text.replace(anchor, extra + "\n" + anchor)


def main():
    (OUT / "private").mkdir(parents=True, exist_ok=True)
    # Private functions resolve alongside their public callers.
    for src in (FX / "private").glob("*.m"):
        shutil.copyfile(src, OUT / "private" / src.name)
    for src in FX.glob("fx_*.m"):
        shutil.copyfile(src, OUT / src.name)

    table = json.loads(Path("hardware/link/widths/wide_f1.json").read_text())
    (OUT / "hist_names.h").write_text(
        ",\n".join(f'"{key}"' for key in list(table["nodes"]) + ["vit.soft"]) + "\n"
    )
    acc = OUT / "private/fx_integer_acc.m"
    acc.write_text(insert(acc.read_text(), " if fx_trace('enabled') && n>0",
        """ if any(startsWith(name, {'agc.', 'search.', 'pilot.', 'rake.'})) && n > 0
  if isempty(pre), pre = cumsum(v,1); end
  heuristic_hist('record', name, pre, x.fmt.F);
 end"""))
    fir = LINK / "link_fx_fir.m"
    (OUT / fir.name).write_text(insert(fir.read_text(), "        qRe = filter(h.q, 1, real(xExt.q));",
        """        if strcmp(name, 'mf')
            heuristic_hist('fir', real(xExt.q), imag(xExt.q), h.q, fa.F);
        end"""))
    pilot = LINK / "link_fx_pilot_ma.m"
    pilot_text = pilot.read_text()
    for line, value in (
        ("maState.accActiveQ(f) = maState.accActiveQ(f) - yOutQ;", "maState.accActiveQ(f)"),
        ("maState.accActiveQ(f) = maState.accActiveQ(f) + yCurQ;", "maState.accActiveQ(f)"),
        ("maState.accNextQ(f) = maState.accNextQ(f) + yCurQ;", "maState.accNextQ(f)"),
    ):
        pilot_text = pilot_text.replace(line, line + "\n" +
            f"                        heuristic_hist('record', 'pilot.maAcc', {value}, fAcc.F);")
    (OUT / pilot.name).write_text(pilot_text)

    (OUT / "fx_trace.m").write_text("""function out = fx_trace(action, name, value)
% Collect physical values while leaving the simulation fast paths enabled.
out = false;
if strcmp(action, 'record')
    heuristic_hist('record', name, value, 0);
end
end
""")
    subprocess.run(
        ["nice", "-n", "10", "matlab", "-singleCompThread", "-batch",
         f"mex('-R2018a', '-O', '-I{OUT}', '-outdir', '{OUT}', '{HERE / 'heuristic_hist.cpp'}');"],
        check=True,
    )


if __name__ == "__main__":
    main()
