"""Find candidate reductions from reachable fixed-point values."""

import math
import sys

import numpy as np

from slot import ROOT

sys.path.insert(0, str(ROOT / "hardware/link/scripts"))
from gen_width_pkg import PILOT_AMP, TRAFFIC_AMP, compute_is95_taps


def rails(width):
    return -(1 << (width - 1)), (1 << (width - 1)) - 1


def rounded(codes):
    down = np.floor(codes)
    return down + ((codes - down) >= .5)


def fixed(codes, width, fraction):
    return np.clip(rounded(np.ldexp(codes, fraction)), *rails(width))


def fit_width(minimum, maximum):
    # Negative two's-complement rail has one extra code.
    return 1 + max(1, max(-int(minimum) - 1, int(maximum)).bit_length())


def transfer(source, dest):
    dest_width, dest_fraction = dest
    src_width, src_fraction = source
    return fixed(np.ldexp(np.asarray(rails(src_width), dtype=float), -src_fraction),
                 dest_width, dest_fraction)


def preserve_coefficient(shift_values, old_coef, symbol, gains):
    old_width, old_f = old_coef
    width, symbol_f = symbol

    def outputs(coef_width, coef_f):
        coef_values = np.ldexp(fixed(gains, coef_width, coef_f), -coef_f)
        return fixed(coef_values[:, None] * shift_values, width, symbol_f)

    reference = outputs(old_width, old_f)
    for new_width in range(2, old_width):
        for new_f in range(min(old_f, new_width + 2) + 1):
            if np.array_equal(reference, outputs(new_width, new_f)):
                return new_width, new_f
    return old_coef


def preserve_shift(acc, shift, coefficient, symbol, gains):
    acc_width, acc_f = acc
    shift_width, shift_f = shift
    gain_codes = np.ldexp(fixed(gains, *coefficient), -coefficient[1])
    lo, hi = rails(acc_width)
    shifted_acc = np.ldexp(np.arange(lo, hi + 1, dtype=float), -acc_f - 6)

    def values(width, fraction):
        return np.ldexp(fixed(shifted_acc, width, fraction), -fraction)

    old_values = values(*shift)
    reference = fixed(gain_codes[:, None] * old_values, *symbol)
    for width in range(2, shift_width):
        for fraction in range(shift_f, -1, -1):
            candidate = values(width, fraction)
            if np.array_equal(reference, fixed(gain_codes[:, None] * candidate, *symbol)):
                return (width, fraction), np.unique(candidate)
    return shift, np.unique(old_values)


def exact_moves(table):
    nodes = table["nodes"]
    moves = {}
    for source_key, dest_key in [
        ("adc.out", "agc.detector"),
        ("adc.out", "mf.input"),
        ("mf.out", "finger.input"),
        ("mf.out", "search.input"),
    ]:
        dest_width, dest_f = nodes[dest_key]
        lo, hi = transfer(nodes[source_key], nodes[dest_key])
        candidate = fit_width(lo, hi)
        if candidate < dest_width:
            moves[dest_key] = (candidate, dest_f)

    detector = moves.get("agc.detector", nodes["agc.detector"])
    code = max(abs(transfer(nodes["adc.out"], detector)))
    width, fraction = nodes["agc.sq"]
    energy = fixed(np.array([0., math.ldexp(2 * code**2, -2 * detector[1])]), width, fraction)
    candidate = fit_width(*energy)
    if candidate < width:
        moves["agc.sq"] = (candidate, fraction)

    input_width, input_f = moves.get("mf.input", nodes["mf.input"])
    coef_w, coef_f = nodes["mf.coef"]
    taps = fixed(np.array(compute_is95_taps()), coef_w, coef_f)
    coef_codes = np.ldexp(taps, -coef_f)
    width = fit_width(taps.min(), taps.max())
    if width < coef_w:
        moves["mf.coef"] = (width, coef_f)
    input_values = np.ldexp(np.asarray(rails(input_width), dtype=float), -input_f)
    w_product, f_product = nodes["mf.product"]
    products = fixed(input_values[:, None] * coef_codes, w_product, f_product)
    bounds = products.min(axis=0), products.max(axis=0)
    product_width = fit_width(bounds[0].min(), bounds[1].max())
    if product_width < w_product:
        moves["mf.product"] = (product_width, f_product)

    # Carry bounds between the coherent sum and nonnegative energy stages.
    # The hardware uses 24 coherent windows of 1024 chips per frame.
    coh_w, coh_f = nodes["search.cohAcc"]
    scaled_w, scaled_f = nodes["search.cohScaled"]
    scl = fixed(np.ldexp(np.array(rails(coh_w), dtype=float), -coh_f - 10),
                scaled_w, scaled_f)
    if fit_width(*scl) < scaled_w:
        moves["search.cohScaled"] = (fit_width(*scl), scaled_f)
    sq_w, sq_f = nodes["search.sq"]
    max_squared = 2. * np.ldexp(max(abs(scl)), -scaled_f)**2
    max_sq = fixed(np.array([max_squared]), sq_w, sq_f)[0]
    if fit_width(0, max_sq) < sq_w:
        moves["search.sq"] = (fit_width(0, max_sq), sq_f)
    eng_w, eng_f = nodes["search.instEnergy"]
    per_window = rounded(np.ldexp(max_sq, eng_f - sq_f))
    max_energy = min(rails(eng_w)[1], 24 * per_window)
    if fit_width(0, max_energy) < eng_w:
        moves["search.instEnergy"] = (fit_width(0, max_energy), eng_f)
    iir = ("search.iirDiff", "search.iirStep", "search.avgEnergy")
    if all(nodes[node][1] == eng_f for node in iir):
        # Every post-initialization update moves toward the instantaneous
        # energy. Rounding at the common binary point cannot overshoot.
        diff_range = (-max_energy, max_energy)
        step_range = rounded(.5 * np.asarray(diff_range))
        for node, values in zip(iir, (diff_range, step_range, (0, max_energy)), strict=True):
            if fit_width(*values) < nodes[node][0]:
                moves[node] = (fit_width(*values), eng_f)

    for group, gains in [
        ("pilot", np.array([1 / (math.sqrt(2.) * PILOT_AMP)])),
        ("rake", np.sqrt(np.array([1., 2., 4.])) / (math.sqrt(2.) * TRAFFIC_AMP)),
    ]:
        acc = nodes[f"{group}.acc"]
        shift_key = f"{group}.shift"
        coef_key = f"{group}.scaleCoef"
        old = nodes[coef_key]
        shift = nodes[shift_key]
        symbol = nodes[f"{group}.sym"]
        if acc[0] > 15 or shift[0] > 16:
            continue
        narrower, reach = preserve_shift(acc, shift, old, symbol, gains)
        if narrower[0] < shift[0]:
            moves[shift_key] = narrower
        candidate = preserve_coefficient(reach, old, symbol, gains)
        if candidate[0] < old[0]:
            moves[coef_key] = candidate
    return moves
