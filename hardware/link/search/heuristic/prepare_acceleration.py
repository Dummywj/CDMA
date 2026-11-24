#!/usr/bin/env python3
"""Put optional bit-exact MATLAB validation kernels in the ignored results tree."""
from pathlib import Path
import subprocess

from prepare_instrument import insert

HERE = Path(__file__).resolve().parent
OUT = Path("results/link-search/heuristic/accelerated").resolve()
LINK = Path("matlab/link_fx")
FIXED = Path("matlab/fixed")

AGC = """if useFxAdc && useFxAgc && ~cfg.recordRanges && ~fx_strict() && ~fx_trace('enabled')
    % The gain LUT uses the same scalar power expression as the reference loop.
    gains = arrayfun(@(idx) 10^((idx * cfg.agcStepDb) / 20), minIdx:maxIdx);
    formats = [fAdc.W, fAdc.F; fDet.W, fDet.F; fSq.W, fSq.F; fAcc.W, fAcc.F];
    [y, gainTrace, lastGain] = heuristic_kernels('agc', x, formats.', gains, block, ...
        gainIdx - minIdx, [tLoFx.q tHiFx.q], frozen);
    blockGainsDb = (gainTrace + minIdx) * cfg.agcStepDb;
    blockGainsLin = reshape(gains(gainTrace + 1), [], 1);
    gainIdx = lastGain + minIdx;
    gainDb = gainIdx * cfg.agcStepDb;
else"""
SEARCH = """    if ~recRanges && ~fx_strict() && ~fx_trace('enabled')
        formats = [fDes.W, fDes.F; fCoh.W, fCoh.F; fScl.W, fScl.F; ...
            fSq.W, fSq.F; fEn.W, fEn.F];
        instQ = heuristic_kernels('search', rxFx.q, pnI, pnQ, delays, ...
            formats.', [osr Nc M shiftCoh], fIn.F);
    else"""
VIT = """if fixed && ~wrap && F == 1 && ~fx_trace('enabled')
    [decoded, ties, spread] = heuristic_kernels('decode', branch, tab.pred, tab.out, ...
        cfg.depth, cfg.metricWidth, cfg.terminated);
    info = struct('acsTies', ties, 'maxSpread', spread, 'config', cfg);
    return
end"""


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    agc = (LINK / "link_fx_agc_step.m").read_text()
    agc = insert(agc, "for b = 1:numBlocks", AGC)
    agc = insert(agc, "state.gainIdx = gainIdx;", "end")
    (OUT / "link_fx_agc_step.m").write_text(agc)

    search = (LINK / "link_fx_searcher_step.m").read_text()
    search = insert(search, "    instQ = zeros(numDelays, 1);", SEARCH)
    search = insert(search, "    instFx = fx_value(instQ, fEn);", "    end")
    (OUT / "link_fx_searcher_step.m").write_text(search)

    vit = (FIXED / "vit_decode.m").read_text()
    vit = insert(vit, "pm = zeros(256,F); valid = false(256,1); valid(1)=true;", VIT)
    (OUT / "vit_decode.m").write_text(vit)
    subprocess.run(
        ["nice", "-n", "10", "matlab", "-singleCompThread", "-batch",
         f"mex('-R2018a', '-O', '-outdir', '{OUT}', '{HERE / 'heuristic_kernels.cpp'}');"],
        check=True,
    )


if __name__ == "__main__":
    main()
