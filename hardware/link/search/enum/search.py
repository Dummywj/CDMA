#!/usr/bin/env python3
"""Enumerate receiver width tables with area bounds on the unresolved boxes."""

import argparse
from collections import Counter
from copy import deepcopy
from functools import lru_cache
import heapq
from itertools import count, product
import json
import math
from multiprocessing import Pool
from pathlib import Path
import platform
import sys
import time
from types import FunctionType

LINK = Path(__file__).resolve().parents[2]
ROOT = LINK.parents[1]
sys.path[:0] = [str(LINK / "cost"), str(LINK / "noise")]

from area_bound import AreaBound
from link_structural_cost import STRUCTURAL_MODEL_JSON, estimate_structural_area
import link_noise_model as noise

BASE = json.loads((LINK / "widths/wide_f1.json").read_text())
PARAMS = noise._load_params()
AREA_MODEL = json.loads(STRUCTURAL_MODEL_JSON.read_text())
NODES = tuple(BASE["nodes"])
VIT = ("q", "shift", "branchWidth", "metricWidth", "depth")
FIELDS = [f"{node}.{part}" for node in NODES for part in ("I", "F")]
FIELDS += ["vit." + field for field in VIT] + ["agc.targetPower"]
INDEX = {name: index for index, name in enumerate(FIELDS)}
DEPTH = INDEX["vit.depth"]
POWER = INDEX["agc.targetPower"]
POWER_LIMITS = PARAMS["validated_scalar_ranges"]["agc.targetPower"]
POWERS = tuple(2.0 ** (k / 16) for k in range(-16, 17)
               if POWER_LIMITS[0] <= 2.0 ** (k / 16) <= POWER_LIMITS[1])
BUDGETS = (0.18, 0.23, 0.28)
KEEP = (1, 1, 6)
SCENARIOS = ("awgn_9600", "qs_2_7", "qs_2_7p5")
QS_LIMIT = 0.4
AWGN_DEPTH = tuple(noise._interp_vit_depth(d, False, PARAMS) for d in range(193))
FRONT_NODES = ("mf.input", "mf.product", "mf.acc", "mf.out", "finger.input", "finger.despread")
QVAR = tuple(math.ldexp(1.0, -2 * f) / 12.0 for f in range(105))
SEARCH_PEAKS = {
    node: max(PARAMS["node_ref_peaks"][node][scenario] for scenario in ("awgn", "qs"))
    for node in PARAMS["decision_bounds"] if node.startswith("search.")
}
MODEL = noise.evaluate_noise_model


def encode(cfg):
    formats = [(w - f - 1, f) for w, f in (cfg["nodes"][node] for node in NODES)]
    values = [value for pair in formats for value in pair]
    values.extend(cfg["vit"][field] for field in VIT)
    values.append(POWERS.index(cfg["agc"]["targetPower"]))
    return tuple(values)


def decode(key):
    cfg = deepcopy(BASE)
    cfg["nodes"] = {
        node: [integer + fraction + 1, fraction]
        for node, integer, fraction in zip(NODES, key[::2], key[1::2])
    }
    cfg["vit"].update(zip(VIT, key[2 * len(NODES):]))
    cfg["agc"]["targetPower"] = POWERS[key[POWER]]
    return cfg


def metric_bound(q, shift):
    return PARAMS["calibration"]["vit_metric_width_observed"].get(
        f"q{q}_s{shift}", (18 * ((1 << q) - 1)).bit_length()
    )


def valid_format(key):
    for index, node in enumerate(NODES):
        i, f = key[2 * index:2 * index + 2]
        w = i + f + 1
        if not (1 <= w <= 53 and 0 <= f <= 52):
            return False
        limits = PARAMS["validated_node_ranges"].get(node)
        if limits and not all(
            limits[field][0] <= value <= limits[field][1]
            for field, value in (("I", i), ("F", f), ("W", w))
        ):
            return False
    return all(PARAMS["validated_scalar_ranges"]["vit." + field][0]
               <= key[INDEX["vit." + field]]
               <= PARAMS["validated_scalar_ranges"]["vit." + field][1] for field in VIT)


def matches(noise_result):
    losses = tuple(noise_result["scenarios"][name]["total_loss_db"] for name in SCENARIOS)
    # Keep the historical strict 0.4 dB test byte-for-byte reproducible while
    # allowing the requested inclusive limit for tighter re-searches.
    qs_limit = QS_LIMIT if QS_LIMIT == 0.4 else QS_LIMIT + 1e-12
    return losses, noise_result["feasible"] and max(losses[1:]) < qs_limit


adc_state_for = lru_cache(maxsize=None)(noise._bussgang_adc)


@lru_cache(maxsize=None)
def mf_state_for(width, fraction):
    return noise._mf_coef_loss(width, fraction, PARAMS)


def scale_ratio(cfg):
    phy = PARAMS["phy"]
    pilot = noise.INV_SQRT2 / (10.0 ** (phy["pilot_amp_db"] / 20.0))
    rake = noise.INV_SQRT2 / phy["traffic_amp"]
    return (noise._fx_quant_val(pilot, *cfg["nodes"]["pilot.scaleCoef"]) / pilot) * (
        noise._fx_quant_val(rake, *cfg["nodes"]["rake.scaleCoef"]) / rake
    )


def depth_sweep(key):
    """Enumerate exact loss on the depth axis, reusing identical channel points."""
    cfg = decode(key)
    # The ADC model defines these states as infeasible before any downstream
    # processing. The early exit also saves the downstream model calls.
    adc_state = adc_state_for(*cfg["nodes"]["adc.out"], cfg["agc"]["targetPower"])
    if not adc_state[3]:
        return [], 0, 0, 0
    # Reusing the original function's channel-point return values avoids
    # repeating ADC-to-Viterbi calculations at each depth. Depth is applied
    # by the outer function after the channel point has been evaluated.
    @lru_cache(maxsize=None)
    def channel(gain, paths, ebno, adc, mf, scale):
        return noise._eval_channel_point(cfg, PARAMS, gain, paths, ebno, adc, mf, scale)

    def cached_point(candidate, params, gain, paths, ebno, adc, mf, scale):
        return channel(gain, paths, ebno, adc, mf, scale)

    point = channel(
        1.0, 1, PARAMS["operating_points"]["awgn_9600_ebno_db"],
        adc_state, mf_state_for(*cfg["nodes"]["mf.coef"]), scale_ratio(cfg)
    )
    if round(point["loss_db"] + AWGN_DEPTH[192], 5) > BUDGETS[-1]:
        return [], 0, 1, 0

    assess = FunctionType(MODEL.__code__, {
        **MODEL.__globals__,
        "_eval_channel_point": cached_point,
        "_bussgang_adc": adc_state_for,
        "_mf_coef_loss": lambda w, f, params: mf_state_for(w, f),
    }, argdefs=MODEL.__defaults__)
    rows = []
    calls = 1
    part = cfg["vit"]
    part["depth"] = 192
    full = assess(cfg)
    full_losses, full_feasible = matches(full)
    if not full_feasible:
        return rows, calls, channel.cache_info().misses, 0

    # Full-depth AWGN loss is rounded to 1e-5 dB. Account for that rounding
    # and the same rounding of a candidate before rejecting any depth.
    if full_losses[0] > BUDGETS[-1]:
        return rows, calls, channel.cache_info().misses, 0
    remaining = [k if full_losses[0] <= b else 0 for b, k in zip(BUDGETS, KEEP)]
    areas = 0
    for depth in range(1, 193):
        if not any(remaining[i] and full_losses[0] + AWGN_DEPTH[depth] <= b + 0.000010001
                   for i, b in enumerate(BUDGETS)):
            continue
        part["depth"] = depth
        if depth == 192:
            result = full
        else:
            result = assess(cfg)
            calls += 1
        losses, feasible = matches(result)
        budgets = [
            i for i, b in enumerate(BUDGETS)
            if remaining[i] and feasible and losses[0] <= b
        ]
        if budgets:
            areas += 1
            area = estimate_structural_area(cfg, include_sensitivity=False)["total_area"]
            ranked_key = key[:DEPTH] + (depth,) + key[DEPTH + 1:]
            rows.append((area, ranked_key, losses))
        for index in budgets:
            remaining[index] -= 1
        if not any(remaining):
            break
    return rows, calls, channel.cache_info().misses, areas


def seed_configs():
    """Cartesian enumeration of starting profiles for an early area incumbent."""
    fractions = {
        "mf.input": 3, "mf.product": 7, "mf.acc": 7, "mf.out": 3,
        "finger.input": 3, "finger.despread": 3, "pilot.acc": 3,
        "rake.acc": 3, "pilot.shift": 5, "rake.shift": 5, "rake.sym": 5,
        "pilot.sym": 4, "pilot.maAcc": 4, "pilot.hHat": 6,
        "rake.weighted": 9, "rake.mrc": 9, "rake.soft": 9,
    }
    base_ints = {
        "mf.input": 2, "mf.product": 1, "mf.acc": 2, "mf.out": 2,
        "finger.input": 2, "finger.despread": 2, "pilot.acc": 8,
        "rake.acc": 6, "pilot.shift": 2, "rake.shift": 1, "rake.sym": 1,
        "pilot.sym": 1, "pilot.maAcc": 6, "pilot.hHat": 0,
        "rake.weighted": 0, "rake.mrc": 0, "rake.soft": 0,
    }
    q_min, q_max = PARAMS["validated_scalar_ranges"]["vit.q"]
    shift_min, shift_max = PARAMS["validated_scalar_ranges"]["vit.shift"]
    settings = product(
        range(0, len(POWERS), 2), (2, 3), (3, 4, 5, 6),
        range(q_min, q_max + 1), range(shift_min, shift_max + 1),
        (0, 1), (0, 1),
    )
    for power, adc_i, adc_f, q, shift, wide_linear, tight in settings:
        cfg = deepcopy(BASE)
        cfg["agc"]["targetPower"] = POWERS[power]
        cfg["vit"].update(q=q, shift=shift, branchWidth=q + 1,
                          metricWidth=metric_bound(q, shift), depth=192)
        n = cfg["nodes"]
        for node, limit in PARAMS["decision_bounds"].items():
            integer, fraction = limit["min_I"], limit["min_F"]
            if node == "search.cohAcc" and not tight:
                fraction += 1
            n[node] = [integer + fraction + 1, fraction]
        for node, f in fractions.items():
            i = base_ints[node] + wide_linear
            n[node] = [i + f + 1, f]
        n["adc.out"] = [adc_i + adc_f + 1, adc_f]
        n["mf.coef"] = [7, 6]
        prepare_seed(cfg)
        yield encode(cfg)
    yield encode(BASE)


def prepare_seed(cfg):
    """Place the starting profiles inside N5's measured saturation ranges."""
    p_target = cfg["agc"]["targetPower"]
    peak_table = PARAMS["node_ref_peaks"]
    nodes = cfg["nodes"]

    def cover(node, peak):
        width, fraction = nodes[node]
        while noise._rounded_code(peak, fraction) >= 1 << (width - 1):
            width += 1
        nodes[node] = [width, fraction]

    for node, limits in PARAMS["datapath_clip_rails"].items():
        scale = p_target if node in noise.POWER_NODES else math.sqrt(p_target)
        cover(node, max(limits) * scale)
    for node in PARAMS["decision_bounds"]:
        if not node.startswith("search."):
            continue
        peak = max(peak_table[node]["awgn"], peak_table[node]["qs"])
        cover(node, peak * (p_target if node in noise.POWER_NODES else math.sqrt(p_target)))
    high = cfg["agc"]["blockSamples"] * p_target * 10 ** (cfg["agc"]["stepDb"] / 20)
    cover("agc.detector", math.sqrt(high) + 0.5)
    cover("agc.sq", high + 1.0)
    nodes["rake.repAcc"] = nodes["rake.soft"][:]


def replace(key, changes):
    value = list(key)
    for field, new in changes.items():
        value[INDEX[field]] = new
    return tuple(value)


def width_boxes(centers, step):
    """Enumerate local Cartesian boxes to tighten the initial upper bounds."""
    groups = (
        ("adc.out.I", "adc.out.F", "mf.coef.I", "mf.coef.F", "agc.targetPower"),
        ("mf.input.F", "mf.product.F", "mf.acc.F", "mf.out.F", "finger.input.F"),
        ("finger.despread.F", "pilot.acc.F", "rake.acc.F", "pilot.shift.F", "rake.shift.F"),
        ("pilot.scaleCoef.I", "pilot.scaleCoef.F", "rake.scaleCoef.I", "rake.scaleCoef.F"),
        ("pilot.sym.F", "pilot.maAcc.F", "pilot.hHat.F", "rake.sym.F"),
        ("rake.weighted.F", "rake.mrc.F", "rake.soft.F", "rake.repAcc.F", "rake.repAcc.I"),
        ("vit.q", "vit.shift", "agc.targetPower"),
        ("search.input.F", "search.despread.F", "search.cohAcc.F", "search.cohScaled.F"),
        ("search.cohScaled.I", "search.sq.I", "search.instEnergy.I", "search.avgEnergy.I"),
        ("agc.detector.I", "agc.sq.I", "agc.acc.I", "agc.targetPower"),
        ("pilot.sym.I", "pilot.sym.F", "pilot.hHat.I", "pilot.hHat.F", "agc.targetPower"),
        ("rake.sym.I", "rake.sym.F", "rake.soft.I", "rake.soft.F", "agc.targetPower"),
    )
    for center in centers:
        for fields in groups:
            options = []
            for name in fields:
                current = center[INDEX[name]]
                delta = step if name == "agc.targetPower" else 1
                options.append(range(current - delta, current + delta + 1, delta))
            for values in product(*options):
                yield updated_seed(center, dict(zip(fields, values)))
        for node in NODES:
            for i_delta, f_delta in product(range(-2, 2), (-1, 0, 1)):
                changes = {
                    node + ".I": center[INDEX[node + ".I"]] + i_delta,
                    node + ".F": center[INDEX[node + ".F"]] + f_delta,
                }
                if node in ("agc.acc", "agc.threshLo", "agc.threshHi"):
                    for threshold in ("agc.acc", "agc.threshLo", "agc.threshHi"):
                        changes[threshold + ".F"] = changes[node + ".F"]
                yield updated_seed(center, changes)


def updated_seed(center, changes):
    changes["vit.depth"] = 192
    key = replace(center, changes)
    q, shift = (key[INDEX["vit." + field]] for field in ("q", "shift"))
    if not (1 <= q <= 16 and 0 <= shift <= 52 and 0 <= key[POWER] < len(POWERS)):
        return None
    return replace(key, {"vit.branchWidth": q + 1, "vit.metricWidth": metric_bound(q, shift)})


def combine_profiles(centers):
    """Enumerate recombinations of the current budget winners' module profiles."""
    if not centers:
        return
    front = [n for n in NODES if n.startswith(("adc.", "mf."))]
    decision = [n for n in NODES if n.startswith(("agc.", "search."))]
    fingers = [n for n in NODES if n.startswith("finger.") or (
        n.startswith(("pilot.", "rake.")) and n.endswith((".acc", ".shift", ".scaleCoef"))
    )]
    pilot = [n for n in NODES if n.startswith("pilot.") and n not in fingers]
    rake = [n for n in NODES if n.startswith("rake.") and n not in fingers]
    node_groups = (front, decision, fingers, pilot, rake)
    groups = [[INDEX[n + "." + field] for n in nodes for field in ("I", "F")] for nodes in node_groups]
    groups[0].append(POWER)
    groups.append([INDEX["vit." + field] for field in VIT if field != "depth"])
    profiles = [sorted({tuple(center[axis] for axis in axes) for center in centers}) for axes in groups]
    for combination in product(*profiles):
        key = list(centers[0])
        key[DEPTH] = 192
        for axes, values in zip(groups, combination):
            for axis, value in zip(axes, values):
                key[axis] = value
        yield tuple(key)


class Rankings:
    def __init__(self):
        self.rows = [[] for _ in BUDGETS]

    def add(self, row):
        for k, b, rows in zip(KEEP, BUDGETS, self.rows):
            if row[2][0] <= b and row not in rows:
                rows.append(row)
                rows.sort()
                del rows[k:]

    def limit(self, index):
        rows = self.rows[index]
        return rows[-1][0] if len(rows) == KEEP[index] else math.inf


def collect(pool, candidates, rankings, seen, stats):
    fresh = []
    for key in candidates:
        if key is not None and key not in seen and valid_format(key):
            seen.add(key)
            fresh.append(key)
    for rows, calls, points, areas in pool.imap(depth_sweep, fresh, chunksize=12):
        stats.update({"depth_families": 1, "noise": calls, "channel_points": points, "area": areas})
        for row in rows:
            rankings.add(row)


def restrict(box, budget):
    box = list(box)

    def intersect(index, lo, hi):
        a, b = box[index]
        box[index] = max(a, lo), min(b, hi)

    def rails_for(node, limits):
        scale = power if node in noise.POWER_NODES else math.sqrt(power)
        required = min(limits) * scale
        i = INDEX[node + ".I"]
        f_max = box[INDEX[node + ".F"]][1]
        lo = next((j for j in range(box[i][0], box[i][1] + 1)
                   if math.ldexp(1.0, j) - math.ldexp(1.0, -f_max) >= required - 1e-12), 53)
        intersect(i, lo, 52)

    for index, node in enumerate(NODES):
        i, f = box[2 * index:2 * index + 2]
        w_min, w_max = PARAMS["validated_node_ranges"].get(node, {}).get("W", (1, 53))
        intersect(2 * index, w_min - 1 - f[1], w_max - 1 - f[0])
        intersect(2 * index + 1, w_min - 1 - i[1], w_max - 1 - i[0])
        if node in PARAMS["decision_bounds"]:
            intersect(2 * index + 1, PARAMS["decision_bounds"][node]["min_F"], 52)
    intersect(INDEX["pilot.sym.F"], 2, 52)
    power = POWERS[box[POWER][0]]
    for node, limits in PARAMS["datapath_clip_rails"].items():
        rails_for(node, [max(limits)])
    # Searcher saturation is allowed by any measured profile. Ignoring the
    # cross-node disjunction when taking each minimum relaxes the domain.
    search_modes = [
        profile["rails"] for profile in PARAMS["search_saturation_profiles"]
        if all(box[INDEX[node + ".F"]][1] >= profile["min_fraction"] for node in profile["rails"])
    ]
    for node, peak in SEARCH_PEAKS.items():
        rails_for(node, [peak] + [mode[node] for mode in search_modes])
    for field in ("I", "F"):
        soft = INDEX["rake.soft." + field]
        repetition = INDEX["rake.repAcc." + field]
        intersect(repetition, box[soft][0], 52)
        intersect(soft, -52, box[repetition][1])
    agc_frac = [INDEX[node + ".F"] for node in ("agc.acc", "agc.threshLo", "agc.threshHi")]
    lo = max(box[i][0] for i in agc_frac)
    hi = min(box[i][1] for i in agc_frac)
    for index in agc_frac:
        intersect(index, lo, hi)
    q = box[INDEX["vit.q"]]
    shift = box[INDEX["vit.shift"]]
    branch = INDEX["vit.branchWidth"]
    metric = INDEX["vit.metricWidth"]
    intersect(branch, q[0] + 1, q[1] + 6)
    # Six strictly cheaper tables with identical noise dominate every width
    # after the first six. Keep the union over this q/shift interval.
    metric_lo, metric_hi = metric_interval(q, shift)
    intersect(metric, metric_lo, metric_hi + 5)
    if any(a > b for a, b in box):
        return None
    adc_axes = (INDEX["adc.out.I"], INDEX["adc.out.F"], POWER)
    adc_limits = tuple(box[axis] for axis in adc_axes)
    # A box admits its deepest option, which gives the smallest depth loss.
    deepest = box[DEPTH][1]
    envelope = adc_interval(adc_limits, deepest, budget)
    if envelope is None:
        return None
    admissible, loss_floor, front_floors = envelope
    for axis, limits in zip(adc_axes, admissible):
        intersect(axis, *limits)
    for node, floor in zip(FRONT_NODES, front_floors):
        intersect(INDEX[node + ".F"], floor, 52)
    first_depth = next(
        (d for d in range(1, 193) if AWGN_DEPTH[d] + loss_floor <= budget + 0.000005001),
        193,
    )
    intersect(DEPTH, first_depth, 192)
    mf_i = INDEX["mf.coef.I"]
    mf_f = INDEX["mf.coef.F"]
    if all(a <= b for a, b in (box[mf_i], box[mf_f], box[DEPTH])):
        limits = coefficient_interval(box[mf_i], box[mf_f], deepest, budget - loss_floor)
        if limits is None:
            return None
        intersect(mf_i, *limits[0])
        intersect(mf_f, *limits[1])
    return tuple(box) if all(a <= b for a, b in box) else None


@lru_cache(maxsize=None)
def coefficient_interval(integers, fractions, depth, budget):
    # MF mismatch and its excess ISI enter AWGN as nonnegative dB terms.
    phy = PARAMS["phy"]
    ap = 10.0 ** (phy["pilot_amp_db"] / 20.0)
    sync = 10.0 ** (phy["sync_amp_db"] / 20.0)
    traffic = phy["traffic_amp"]
    stx = 1.0 / math.sqrt(ap * ap + sync * sync + traffic * traffic)
    sig_w2 = (traffic * stx) ** 2 * (phy["chips_per_frame"] / phy["payload_bits_9600"])
    sig_w2 /= 10.0 ** (PARAMS["operating_points"]["awgn_9600_ebno_db"] / 10.0)
    admissible = []
    for i in range(integers[0], integers[1] + 1):
        for f in range(fractions[0], fractions[1] + 1):
            w = i + f + 1
            if 1 <= w <= 53:
                mismatch, isi = mf_state_for(w, f)
                loss = mismatch + 10.0 * math.log10(1.0 + isi / sig_w2)
                if loss + AWGN_DEPTH[depth] <= budget + 0.000005001:
                    admissible.append((i, f))
    if not admissible:
        return None
    i, f = zip(*admissible)
    return (min(i), max(i)), (min(f), max(f))


@lru_cache(maxsize=None)
def adc_loss_bound(integer, fraction, power_index):
    """AWGN noise from the ADC alone, independent of succeeding formats."""
    adc = adc_state_for(integer + fraction + 1, fraction, POWERS[power_index])
    if not adc[3]:
        return None
    point = noise._eval_channel_point(
        BASE, PARAMS, 1.0, 1, PARAMS["operating_points"]["awgn_9600_ebno_db"],
        adc, mf_state_for(*BASE["nodes"]["mf.coef"]), 1.0
    )
    ratio = point["per_node_var"]["adc.out"] / point["sig_n2"]
    gain_over_thermal = ratio / adc[1]
    tap_var = tuple(h2 * (adc[0] * adc[0]) * adc[2] for h2 in PARAMS["_taps2"])
    return ratio, gain_over_thermal, tap_var


def front_fraction_floors(adc_fraction, variance_left, tap_var):
    # In the model, no added noise occurs if the incoming effective precision
    # is already on the output grid. The smallest possible incoming precision
    # therefore gives optimistic local loss for each candidate output width.
    def first_fraction(incoming, distortion):
        return next(f for f in range(min(incoming, 52) + 1)
                    if f == incoming or distortion(f) <= variance_left)

    def pass_through(incoming):
        return first_fraction(incoming, lambda f: QVAR[f] - QVAR[incoming])

    def tap_round(fraction):
        return sum(min(QVAR[fraction], value) for value in tap_var)

    mf_input = pass_through(adc_fraction)
    min_coef = PARAMS["validated_node_ranges"]["mf.coef"]["F"][0]
    mf_product = first_fraction(mf_input + min_coef, tap_round)
    mf_acc = first_fraction(mf_product, tap_round)
    mf_out = first_fraction(mf_acc, lambda f: QVAR[f])
    finger_input = pass_through(mf_out)
    finger_despread = first_fraction(finger_input, lambda f: 0.5 * QVAR[f])
    return mf_input, mf_product, mf_acc, mf_out, finger_input, finger_despread


@lru_cache(maxsize=None)
def adc_interval(limits, depth, budget):
    admissible = []
    loss_floor = math.inf
    front_floors = [53] * len(FRONT_NODES)
    noise_ceiling = 10.0 ** ((budget + 0.000005001 - AWGN_DEPTH[depth]) / 10.0) - 1.0
    w_min, w_max = PARAMS["validated_node_ranges"]["adc.out"]["W"]
    for i, f, power in product(*(range(a, b + 1) for a, b in limits)):
        if not w_min <= i + f + 1 <= w_max:
            continue
        state = adc_loss_bound(i, f, power)
        if state is None or state[0] > noise_ceiling:
            continue
        ratio, gain, tap_var = state
        loss = 10.0 * math.log10(1.0 + ratio)
        if gain > 0:
            # Express each candidate node's distortion before propagation in
            # units of its input variance. Leave extra numerical headroom.
            variance_left = (noise_ceiling - ratio) / gain + 1e-12
            floors = front_fraction_floors(f, variance_left, tap_var)
        else:
            floors = [0] * len(FRONT_NODES)
        admissible.append((i, f, power))
        loss_floor = min(loss_floor, loss)
        front_floors = [min(a, b) for a, b in zip(front_floors, floors)]
    if not admissible:
        return None
    return tuple((min(axis), max(axis)) for axis in zip(*admissible)), loss_floor, front_floors


@lru_cache(maxsize=None)
def metric_interval(q, shift):
    metrics = [metric_bound(a, b) for a in range(q[0], q[1] + 1)
               for b in range(shift[0], shift[1] + 1)]
    return min(metrics), max(metrics)


def initial_box():
    formats = []
    for node in NODES:
        limits = PARAMS["validated_node_ranges"].get(node, {"I": (-52, 52), "F": (0, 52)})
        formats.extend((tuple(limits["I"]), tuple(limits["F"])))
    vit = [tuple(PARAMS["validated_scalar_ranges"]["vit." + field]) for field in VIT]
    return tuple(formats + vit + [(0, len(POWERS) - 1)])


def evaluate_leaf(key):
    cfg = decode(key)
    if not adc_state_for(*cfg["nodes"]["adc.out"], cfg["agc"]["targetPower"])[3]:
        return None
    result = MODEL(cfg)
    losses, feasible = matches(result)
    if feasible and losses[0] <= BUDGETS[-1]:
        area = estimate_structural_area(cfg, include_sensitivity=False)["total_area"]
        return (area, key, losses)
    return None


def validity_edges(cfg):
    values = {}
    for node, limits in PARAMS["validated_node_ranges"].items():
        w, f = cfg["nodes"][node]
        for field, value in (("W", w), ("F", f), ("I", w - f - 1)):
            if value in limits[field] and limits[field][0] != limits[field][1]:
                values[f"{node}.{field}"] = value
    for field, limits in PARAMS["validated_scalar_ranges"].items():
        section, name = field.split(".")
        value = cfg[section][name]
        if value in limits and limits[0] != limits[1]:
            values[field] = value
    return values


def certify(rankings, index, max_boxes, area_bound, stats):
    """Visit boxes in increasing area lower bound; leave a certified frontier."""
    budget = BUDGETS[index]
    ordering = count()
    queue = []
    expanded = 0
    normalized = restrict(initial_box(), budget)
    weights = {
        "vit.depth": 10377, "vit.metricWidth": 21000, "vit.q": 15558,
        "pilot.sym": 20949, "rake.sym": 13142, "rake.soft": 15603,
        "mf.out": 7900, "mf.input": 5900, "search.cohAcc": 5200,
    }

    def enqueue(box):
        if box is None:
            return
        lower = area_bound(box)
        stats["area_bounds"] += 1
        if lower <= rankings.limit(index):
            heapq.heappush(queue, (lower, next(ordering), box))

    enqueue(normalized)
    while queue and (max_boxes == 0 or expanded < max_boxes):
        lower, _, box = heapq.heappop(queue)
        if lower > rankings.limit(index):
            # The heap, including this entry, is already above the cutoff.
            return rankings.rows[index][0][0], 0, expanded
        expanded += 1
        axis = max(range(len(FIELDS)), key=lambda dim: (
            (box[dim][1] - box[dim][0]) * weights.get(
                FIELDS[dim], weights.get(FIELDS[dim].rsplit(".", 1)[0], 350)
            ), -dim
        ))
        lo, hi = box[axis]
        if lo == hi:
            stats["noise"] += 1
            row = evaluate_leaf(tuple(x[0] for x in box))
            if row:
                stats["area"] += 1
                rankings.add(row)
            continue
        mid = (lo + hi) // 2
        for limits in ((lo, mid), (mid + 1, hi)):
            child = box[:axis] + (limits,) + box[axis + 1:]
            enqueue(restrict(child, budget))

    incumbent = rankings.rows[index][0][0] if rankings.rows[index] else math.inf
    return min(incumbent, queue[0][0]) if queue else incumbent, len(queue), expanded


def certify_budget(job):
    index, rankings, box_limit = job
    stats = Counter()
    area_bound = AreaBound(AREA_MODEL, NODES, VIT)
    result = certify(rankings, index, box_limit, area_bound, stats)
    stats["adc_envelope_cache_misses"] = adc_loss_bound.cache_info().misses
    return result, rankings.rows[index], stats


def output_data(path, rankings, certs, stats, started, processes, qs_limit):
    path.mkdir(parents=True, exist_ok=True)
    summary = {
        "host": platform.node(), "processes": processes, "qs_limit_db": qs_limit,
        "effort": stats, "budgets": [], "tables": [],
    }
    for budget, rows, certificate in zip(BUDGETS, rankings.rows, certs):
        lower, boxes, expanded = certificate
        summary["budgets"].append({
            "awgn_budget_db": budget, "best_area": rows[0][0] if rows else None,
            "area_lower_bound": lower if math.isfinite(lower) else None,
            "unresolved_boxes": boxes, "expanded_boxes": expanded,
            "losses": rows[0][2] if rows else None,
            "gap_pct_of_incumbent": 100 * (rows[0][0] - lower) / rows[0][0] if rows else None,
        })
    emitted = set()
    for index, rows in reversed(list(enumerate(rankings.rows))):
        for rank, (area, key, losses) in enumerate(rows, 1):
            if key in emitted:
                continue
            emitted.add(key)
            if index == len(BUDGETS) - 1:
                if qs_limit < 0.4:
                    name = "enum_best" if rank == 1 else f"enum_rank_{rank:02d}"
                else:
                    name = "enum_best" if rank == 1 else f"enum_next_{rank - 1:02d}"
            else:
                name = f"enum_budget_{round(BUDGETS[index] * 100)}"
            cfg = decode(key)
            cfg.update(name=name, description="Receiver width table from S-enum")
            noise_result = MODEL(cfg)
            area_result = estimate_structural_area(cfg, include_sensitivity=False)
            assert area_result["total_area"] == area
            assert matches(noise_result) == (losses, True)
            assert losses[0] <= BUDGETS[index]
            stats.update({"verification_noise": 1, "verification_area": 1})
            constraints = {
                "scenario_slack_db": dict(zip(
                    SCENARIOS, (limit - loss for limit, loss in zip(
                        (BUDGETS[index], 0.4, 0.4), losses
                    ))
                )),
                "decision_bounds_equal": [
                    node + ".F"
                    for node, bounds in PARAMS["decision_bounds"].items()
                    if key[INDEX[node + ".F"]] == bounds["min_F"]
                ],
                "branch_slack_bits": cfg["vit"]["branchWidth"] - noise_result["vit_branch_width_exact"],
                "metric_slack_bits": cfg["vit"]["metricWidth"] - noise_result["vit_metric_width_bound"],
                "validated_range_edges": validity_edges(cfg),
                "max_saturation": {
                    scenario: max(model["sat_prob"].items(), key=lambda z: z[1])
                    for scenario, model in noise_result["scenarios"].items() if model["sat_prob"]
                },
            }
            summary["tables"].append({
                "name": name, "area": area_result, "noise": noise_result, "constraints": constraints
            })
            (path / f"{name}.json").write_text(json.dumps(cfg, indent=2) + "\n")
    summary["seconds"] = time.monotonic() - started
    (path / "summary.json").write_text(json.dumps(summary, indent=2) + "\n")
    print(json.dumps(summary["budgets"], indent=2), flush=True)
    print(dict(stats), flush=True)


def main():
    global QS_LIMIT
    parser = argparse.ArgumentParser(description=__doc__)
    # The task grants the designated compute server 18 total processes.
    max_workers = 17 if platform.node() == "cherry-server" else 5
    parser.add_argument("--processes", type=int, choices=range(1, max_workers + 1), default=5,
                        help="evaluation workers, plus one coordinator")
    parser.add_argument("--rounds", type=int, default=5)
    parser.add_argument("--boxes", type=int, default=10000,
                        help="maximum box expansions per budget (0 for exhaustive traversal)")
    parser.add_argument("--qs-limit", type=float, default=0.4,
                        help="maximum predicted loss for both QS scenarios in dB (default: 0.4)")
    parser.add_argument("--output", type=Path, default=ROOT / "results/link-search/enum")
    args = parser.parse_args()
    if args.qs_limit <= 0:
        parser.error("--qs-limit must be positive")
    QS_LIMIT = args.qs_limit
    started = time.monotonic()
    rankings = Rankings()
    seen = set()
    stats = Counter()
    with Pool(args.processes) as pool:
        collect(pool, seed_configs(), rankings, seen, stats)
        print("seed", [rows[0][0] if rows else None for rows in rankings.rows], dict(stats), flush=True)
        for round_num in range(args.rounds):
            centers = sorted({row[1] for rows in rankings.rows for row in rows[:3]})
            collect(pool, width_boxes(centers, 2 if round_num == 0 else 1), rankings, seen, stats)
            winners = sorted({rows[0][1] for rows in rankings.rows if rows})
            collect(pool, combine_profiles(winners), rankings, seen, stats)
            print("boxes round", round_num + 1, [rows[0][0] if rows else None for rows in rankings.rows],
                  dict(stats), flush=True)
    certificates = []
    with Pool(min(args.processes, len(BUDGETS))) as pool:
        for result, rows, counts in pool.map(
            certify_budget, [(i, rankings, args.boxes) for i in range(len(BUDGETS))]
        ):
            certificates.append(result)
            for row in rows:
                rankings.add(row)
            stats.update(counts)
    output_data(args.output, rankings, certificates, stats, started, args.processes + 1, QS_LIMIT)


if __name__ == "__main__":
    main()
