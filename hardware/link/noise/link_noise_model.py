#!/usr/bin/env python3
"""Theory-based quantisation-noise and Eb/N0 loss model for the CDMA receiver.

Predicts Eb/N0 loss (dB) at BER = 1e-3 relative to the float link across the three
acceptance scenarios:
  - awgn_9600: single-path AWGN 9600 bps (float crossing 2.512 dB)
  - qs_2_7:    quasi-static 2-path Rayleigh [2, 7] 1:0.36 (float crossing 15.167 dB)
  - qs_2_7p5:  quasi-static 2-path Rayleigh [2, 7.5] 1:0.36 (float crossing 15.184 dB)

Callable from Python (`evaluate_noise_model(width_table)`) or CLI:
    python3 hardware/link/noise/link_noise_model.py hardware/link/widths/wide_f1.json
"""
import argparse
import json
import math
from pathlib import Path

NOISE_DIR = Path(__file__).resolve().parent
PARAMS_JSON = NOISE_DIR / "noise_model_params.json"
_PARAMS_CACHE: dict | None = None

SQRT2 = math.sqrt(2.0)
INV_SQRT2 = 1.0 / SQRT2
INV_SQRT2PI = 1.0 / math.sqrt(2.0 * math.pi)

LINEAR_NODES = [
    "adc.out", "mf.input", "mf.product", "mf.acc", "mf.out",
    "finger.input", "finger.despread",
    "rake.acc", "rake.shift", "rake.sym",
    "pilot.acc", "pilot.shift", "pilot.sym", "pilot.maAcc", "pilot.hHat",
    "rake.weighted", "rake.mrc", "rake.soft",
]

ALL_NODES = [
    "adc.out", "agc.detector", "agc.sq", "agc.acc", "agc.threshLo", "agc.threshHi",
    "mf.input", "mf.coef", "mf.product", "mf.acc", "mf.out",
    "search.input", "search.despread", "search.cohAcc", "search.cohScaled",
    "search.sq", "search.instEnergy", "search.iirDiff", "search.iirStep",
    "search.avgEnergy", "search.floorSum",
    "finger.input", "finger.despread",
    "pilot.acc", "pilot.shift", "pilot.scaleCoef", "pilot.sym", "pilot.maAcc", "pilot.hHat",
    "rake.acc", "rake.shift", "rake.scaleCoef", "rake.sym",
    "rake.weighted", "rake.mrc", "rake.repAcc", "rake.soft",
]
SCENARIOS = ("awgn_9600", "qs_2_7", "qs_2_7p5")
POWER_NODES = frozenset(("agc.sq", "agc.acc", "agc.threshLo", "agc.threshHi",
                         "search.sq", "search.instEnergy", "search.iirDiff",
                         "search.iirStep", "search.avgEnergy", "search.floorSum",
                         "rake.weighted", "rake.mrc", "rake.repAcc", "rake.soft"))
AGC_DEFAULTS = dict(targetPower=1.0, stepDb=0.5, blockSamples=1024,
                    minGainDb=-24, maxGainDb=24)
VIT_LIMITS = dict(q=(2, 13), shift=(-52, 52), branchWidth=(1, 53),
                  metricWidth=(2, 40), depth=(1, math.inf))


def _load_params(params_path: Path = PARAMS_JSON) -> dict:
    global _PARAMS_CACHE
    if _PARAMS_CACHE is not None and params_path == PARAMS_JSON:
        return _PARAMS_CACHE
    data = json.loads(Path(params_path).read_text())
    required_checks = ("validated_node_ranges", "validated_scalar_ranges",
                       "datapath_clip_rails", "search_saturation_profiles")
    if params_path != PARAMS_JSON and any(key not in data for key in required_checks):
        defaults = _load_params()
        for key in required_checks:
            data.setdefault(key, defaults[key])
    half = data["is95_half_taps"]
    full = half + list(reversed(half))
    norm = math.sqrt(sum(x * x for x in full))
    taps = [x / norm for x in full]
    data["_taps"] = taps
    # Precompute ideal pulse p0 = conv(h, h) and ideal chip-rate ISI
    p0 = _convolve(taps, taps)
    isi_idx = list(range(47 - 44, 47, 4)) + list(range(47 + 4, 47 + 45, 4))
    data["_isi_idx"] = isi_idx
    data["_isi0"] = sum((p0[i] / p0[47]) ** 2 for i in isi_idx)
    # Precompute log(BER) table
    data["_log_ber"] = [math.log(b) for b in data["awgn_ber_curve"]["ber"]]
    # Resolve the BER transition finely and integrate the remaining strong tail
    # with its actual probability mass rather than two representative weights.
    step = 14.0 / 23.0
    edges = [-9.0 + (i - 0.5) * step for i in range(25)]
    edges += [6.5, 8, 10, 12, 14, 16, 18, 20, 22, 25, math.inf]
    p1, p2 = data["phy"]["qs_path_powers"]
    p1, p2 = p1 / (p1 + p2), p2 / (p1 + p2)

    def survival(gain):
        return (p1 * math.exp(-gain / p1) - p2 * math.exp(-gain / p2)) / (p1 - p2)

    data["_qs_quadrature"] = {}
    for scenario in SCENARIOS[1:]:
        ebno = data["operating_points"][scenario + "_ebno_db"]
        upper_tail = [survival(10.0 ** ((db - ebno) / 10.0)) for db in edges]
        points = []
        for lo, hi, before, after in zip(edges[:-1], edges[1:], upper_tail[:-1], upper_tail[1:]):
            center = (lo + hi) / 2 if math.isfinite(hi) else lo + 1
            points.append((center, 10.0 ** ((center - ebno) / 10.0), before - after))
        data["_qs_quadrature"][scenario] = (1.0 - upper_tail[0], points)
    data["_taps2"] = [x * x for x in taps]
    if params_path == PARAMS_JSON:
        _PARAMS_CACHE = data
    return data


def _convolve(a: list[float], b: list[float]) -> list[float]:
    na, nb = len(a), len(b)
    out = [0.0] * (na + nb - 1)
    for i, ai in enumerate(a):
        for j, bj in enumerate(b):
            out[i + j] += ai * bj
    return out


def _phi(z: float) -> float:
    return INV_SQRT2PI * math.exp(-0.5 * z * z)


def _norm_cdf(z: float) -> float:
    return 0.5 * math.erfc(-z * INV_SQRT2)


def _norm_sf(z: float) -> float:
    return 0.5 * math.erfc(z * INV_SQRT2)


def _rounded_code(val: float, F: int) -> int:
    scaled = math.ldexp(val, F)
    q = math.floor(scaled)
    if (scaled - q) >= 0.5:
        q += 1
    return q


def _fx_quant_val(val: float, W: int, F: int) -> float:
    q = _rounded_code(val, F)
    lo = -(1 << (W - 1))
    hi = (1 << (W - 1)) - 1
    if q < lo:
        q = lo
    elif q > hi:
        q = hi
    return math.ldexp(float(q), -F)


def _quant_gauss_moments(sig_x: float, W: int, F: int) -> tuple[float, float]:
    """Exact E[x*Q(x)] and E[Q(x)^2] for x ~ N(0, sig_x^2) and signed (W, F) quantizer."""
    delta = math.ldexp(1.0, -F)
    if W <= 9:
        k_min = -(1 << (W - 1))
        k_max = (1 << (W - 1)) - 1
        exq = 0.0
        eq2 = 0.0
        inv_s = 1.0 / sig_x
        prev_cdf = 0.0
        prev_pdf = 0.0
        for k in range(k_min, k_max + 1):
            yk = k * delta
            if k == k_max:
                cur_cdf = 1.0
                cur_pdf = 0.0
            else:
                zb = (k + 0.5) * delta * inv_s
                cur_cdf = _norm_cdf(zb)
                cur_pdf = _phi(zb)
            pk = max(0.0, cur_cdf - prev_cdf)
            exq += yk * sig_x * (prev_pdf - cur_pdf)
            eq2 += (yk * yk) * pk
            prev_cdf = cur_cdf
            prev_pdf = cur_pdf
        return exq, eq2
    v_max = ((1 << (W - 1)) - 1) * delta
    z = v_max / sig_x
    sf = _norm_sf(z)
    pz = _phi(z)
    s2 = sig_x * sig_x
    exq = s2 * (1.0 - 2.0 * sf)
    eq2 = s2 * (1.0 - 2.0 * sf - 2.0 * z * pz) + 2.0 * (v_max * v_max) * sf + (1.0 - 2.0 * sf) * (delta * delta / 12.0)
    return exq, eq2


def _bussgang_adc(W: int, F: int, p_target: float) -> tuple[float, float, float, bool]:
    """Solve 2*E[Q(x)^2] = p_target via bisection; return (alpha_B, sig_d2, sig_x2, feasible)."""
    delta = math.ldexp(1.0, -F)
    v_max = ((1 << (W - 1)) - 1) * delta
    v_min = -(1 << (W - 1)) * delta
    max_pow = 2.0 * max(v_max * v_max, v_min * v_min)
    if W < 2 or p_target <= 0.0 or p_target >= 0.96 * max_pow:
        return 0.0, float("inf"), float("inf"), False
    lo = math.sqrt(p_target * 0.5) * 0.5
    hi = max(math.sqrt(p_target * 0.5) * 2.0, 6.0 * max(v_max, delta))
    # Ensure hi brackets p_target
    _, eq2_hi = _quant_gauss_moments(hi, W, F)
    if 2.0 * eq2_hi < p_target:
        return 0.0, float("inf"), float("inf"), False
    for _ in range(28):
        mid = 0.5 * (lo + hi)
        _, eq2 = _quant_gauss_moments(mid, W, F)
        if 2.0 * eq2 < p_target:
            lo = mid
        else:
            hi = mid
    sig_x = 0.5 * (lo + hi)
    sig_x2 = sig_x * sig_x
    exq, eq2 = _quant_gauss_moments(sig_x, W, F)
    alpha_b = exq / sig_x2
    sig_d2 = max(1e-18, eq2 - alpha_b * alpha_b * sig_x2)
    return alpha_b, sig_d2, sig_x2, (alpha_b > 0.1)


def _clip_gauss_var(mu, sig, v_max, centered):
    """Return the clipping probability and overload error power for one stratum."""
    if sig <= 0.0:
        if abs(mu) > v_max:
            return 1.0, 0.0 if centered else (abs(mu) - v_max) ** 2
        return 0.0, 0.0
    z_hi = (v_max - mu) / sig
    z_lo = (-v_max - mu) / sig
    p_hi = _norm_sf(z_hi)
    p_lo = _norm_cdf(z_lo)
    p_sat = min(1.0, p_hi + p_lo)
    if p_sat < 1e-12:
        return p_sat, 0.0
    # E[(max(0, x - v_max))^2] = sig^2 * ((1 + z_hi^2)*p_hi - z_hi*phi(z_hi))
    phi_hi, phi_lo = _phi(z_hi), _phi(z_lo)
    e2_hi = max(0.0, (1.0 + z_hi * z_hi) * p_hi - z_hi * phi_hi)
    z_m = -z_lo
    e2_lo = max(0.0, (1.0 + z_m * z_m) * p_lo - z_m * phi_lo)
    # A fixed fade's mean overload compresses the coherent symbol amplitude.
    # Propagate the fluctuating part as noise within that fade.
    mean_overload = phi_hi - z_hi * p_hi - phi_lo + z_m * p_lo if centered else 0.0
    return p_sat, sig * sig * max(0.0, e2_hi + e2_lo - mean_overload ** 2)


def _positive_overload(mu, sigma, rail):
    z = (rail - mu) / sigma
    return sigma * max(0.0, _phi(z) - z * _norm_sf(z))


def _vit_soft_loss_db(mu_s: float, sig_s: float, q: int, shift: int) -> float:
    """Bussgang SNR loss (dB) of Viterbi unsigned q-bit soft-decision quantizer with step 2^-shift.
    Uses E[Z*Q(mu+sig*Z)] to separate linear gain from distortion variance (always >= 0)."""
    if mu_s <= 0.0 or sig_s <= 0.0:
        return 0.0
    L = (1 << q) - 1
    delta = math.ldexp(1.0, -shift)
    v_fs = 0.5 * L * delta
    if q <= 6:
        # Exact Bussgang moments of Q_v(mu_s + sig_s * Z) over 2^q levels
        # If signal is deeply saturated at the correct rail (mu_s > v_fs + 2*sig_s),
        # clipping is benign (high-SNR sign is preserved; loss <= hard-decision ~2 dB).
        if mu_s > v_fs + 2.5 * sig_s:
            return 2.0
        inv_s = 1.0 / sig_s
        eq = 0.0
        eq2 = 0.0
        ezq = 0.0
        levels = []
        prev_cdf = 0.0
        prev_pdf = 0.0
        for k in range(L + 1):
            yk = (k - 0.5 * L) * delta
            if k == L:
                cur_cdf = 1.0
                cur_pdf = 0.0
            else:
                zb = ((k + 0.5 - 0.5 * L) * delta - mu_s) * inv_s
                cur_cdf = _norm_cdf(zb)
                cur_pdf = _phi(zb)
            pk = max(0.0, cur_cdf - prev_cdf)
            levels.append((yk * inv_s, pk))
            eq += yk * pk
            eq2 += (yk * yk) * pk
            ezq += yk * (prev_pdf - cur_pdf)
            prev_cdf = cur_cdf
            prev_pdf = cur_pdf
        alpha_v = ezq * inv_s
        var_q = max(1e-18, eq2 - eq * eq)
        if alpha_v <= 1e-9 or eq <= 1e-12:
            return 2.0 if mu_s > v_fs else 20.0
        # Exact Bussgang SNR degradation: var_q / (alpha_v * sig_s)^2 >= 1 (Cauchy-Schwarz)
        ratio = var_q / max((alpha_v * sig_s) ** 2, 1e-18)
        loss_db = min(20.0, max(0.0, 10.0 * math.log10(max(1.0, ratio))))
        if v_fs <= mu_s + 4.0 * sig_s and mu_s <= 8.0 * sig_s:
            # Trellis path comparisons sum signed reliabilities only where
            # competing codewords differ. Their tails depend on the tilted
            # moment, rather than on variance around the correct-symbol mean.
            unquantized_tilt = mu_s * inv_s
            tilt = unquantized_tilt
            for _ in range(5):
                first = second = 0.0
                for level, prob in levels:
                    w = prob * math.exp(-tilt * level)
                    first += w * level
                    second += w * level * level
                if second <= 1e-18:
                    break
                tilt = max(0.0, min(2.0 * unquantized_tilt, tilt + first / second))
            moment = sum(prob * math.exp(-tilt * level) for level, prob in levels)
            exponent = -math.log(max(1e-18, moment))
            if exponent > 1e-12:
                loss_db = min(20.0, max(0.0, 10.0 * math.log10(
                    0.5 * unquantized_tilt ** 2 / exponent
                )))
        return loss_db
    # High q: exact truncated Gaussian + granular delta^2/12
    if mu_s > v_fs + 2.5 * sig_s:
        return 2.0
    z_hi = (v_fs - mu_s) / sig_s
    z_lo = (-v_fs - mu_s) / sig_s
    p_hi = _norm_sf(z_hi)
    p_lo = _norm_cdf(z_lo)
    p_in = max(0.0, 1.0 - p_hi - p_lo)
    phi_hi = _phi(z_hi)
    phi_lo = _phi(z_lo)
    eq = mu_s * p_in + sig_s * (phi_lo - phi_hi) + v_fs * (p_hi - p_lo)
    e2_in = (
        (mu_s * mu_s + sig_s * sig_s) * p_in
        + 2.0 * mu_s * sig_s * (phi_lo - phi_hi)
        + (sig_s * sig_s) * (z_lo * phi_lo - z_hi * phi_hi)
    )
    eq2 = e2_in + (v_fs * v_fs) * (p_hi + p_lo) + p_in * (delta * delta / 12.0)
    alpha_v = p_in  # Stein's lemma: E[Z * clip'(mu + sig*Z)] = P(in range)
    var_q = max(1e-18, eq2 - eq * eq)
    if alpha_v <= 1e-9 or eq <= 1e-12:
        return 2.0 if mu_s > v_fs else 20.0
    ratio = var_q / max((alpha_v * sig_s) ** 2, 1e-18)
    return min(20.0, max(0.0, 10.0 * math.log10(max(1.0, ratio))))


def _deadzone_pilot_loss_db(h_mag: float, sig_y: float, F: int, P: int) -> float:
    """Deadzone loss when pilot.sym step Delta = 2^-F exceeds pilot signal amplitude."""
    delta = math.ldexp(1.0, -F)
    if delta <= 1.2 * (h_mag + sig_y):
        return 0.0
    # Compute E[Q(h_mag + sig_y * Z)] over k in [-4, 4]
    inv_s = 1.0 / max(sig_y, 1e-9)
    eq = 0.0
    for k in range(-4, 5):
        yk = k * delta
        za = ((k - 0.5) * delta - h_mag) * inv_s
        zb = ((k + 0.5) * delta - h_mag) * inv_s
        pk = max(0.0, _norm_cdf(zb) - _norm_cdf(za))
        eq += yk * pk
    beta = eq / max(h_mag, 1e-12)
    if beta <= 0.15:
        # Complete deadzone collapse (hHat -> 0)
        return 11.5
    if P == 2 and beta < 0.85:
        # In 2-path QS, weaker finger enters deadzone first -> diversity combining loss
        return max(0.0, -10.0 * math.log10(max(0.2, beta)))
    return 0.0


def _mf_coef_loss(W: int, F: int, params: dict) -> tuple[float, float]:
    """Return (snr_mismatch_db, delta_isi) for quantized 48-tap MF coefficients."""
    h = params["_taps"]
    hq = [_fx_quant_val(x, W, F) for x in h]
    num = sum(a * b for a, b in zip(h, hq))
    den_q = sum(b * b for b in hq)
    if den_q <= 1e-12 or abs(num) <= 1e-12:
        return 30.0, 10.0
    rho = (num * num) / den_q  # sum(h^2) == 1
    mm_db = max(0.0, -10.0 * math.log10(min(1.0, rho)))
    pq = _convolve(h, hq)
    peak = pq[47]
    if abs(peak) <= 1e-12:
        return 30.0, 10.0
    isi_q = sum((pq[i] / peak) ** 2 for i in params["_isi_idx"])
    d_isi = max(0.0, isi_q - params["_isi0"])
    return mm_db, d_isi


def _interp_awgn_ber(g_db: float, params: dict) -> float:
    xs = params["awgn_ber_curve"]["ebno_db"]
    lys = params["_log_ber"]
    hi_slope = params["awgn_ber_curve"]["hi_slope"]
    if g_db <= xs[0]:
        return 0.5
    if g_db >= xs[-1]:
        return min(0.5, math.exp(lys[-1] - hi_slope * (g_db - xs[-1])))
    # Piecewise linear on log(BER) (fast, monotonic, identical in Python & MATLAB)
    for i in range(len(xs) - 1):
        if xs[i] <= g_db <= xs[i + 1]:
            t = (g_db - xs[i]) / (xs[i + 1] - xs[i])
            return min(0.5, math.exp(lys[i] * (1.0 - t) + lys[i + 1] * t))
    return 0.0


def _interp_vit_depth(depth: int, is_qs: bool, params: dict) -> float:
    ds = params["vit_depth_loss_db"]["depth"]
    ys = params["vit_depth_loss_db"]["qs_db" if is_qs else "awgn_db"]
    if depth >= ds[-1]:
        return 0.0
    if depth <= ds[0]:
        return ys[0] * (ds[0] / max(1.0, float(depth)))
    for i in range(len(ds) - 1):
        if ds[i] <= depth <= ds[i + 1]:
            t = (depth - ds[i]) / (ds[i + 1] - ds[i])
            return ys[i] * (1.0 - t) + ys[i + 1] * t
    return 0.0


def _eval_channel_point(
    cfg: dict,
    params: dict,
    G: float,
    P: int,
    ebno_db: float,
    adc_state: tuple[float, float, float, bool],
    mf_state: tuple[float, float],
    scale_ratio: float,
) -> dict:
    """Evaluate total SNR loss and per-node breakdown at a single channel point (G, P, EbNoDb)."""
    nodes = cfg["nodes"]
    vit = cfg["vit"]
    cal = params["calibration"]
    phy = params["phy"]

    Ap = 10.0 ** (phy["pilot_amp_db"] / 20.0)
    As = 10.0 ** (phy["sync_amp_db"] / 20.0)
    At = phy["traffic_amp"]
    R = 1.0  # 9600 bps acceptance scenarios
    Stx = 1.0 / math.sqrt(Ap * Ap + As * As + At * At)
    eb_chip = float(phy["chips_per_frame"]) / float(phy["payload_bits_9600"])
    c_rk = INV_SQRT2 / At
    c_pil = INV_SQRT2 / Ap
    alpha_ma = float(phy["pilot_ma_len"]) / float(phy["pilot_ma_div"])

    sig_w2 = (At * Stx) ** 2 * eb_chip / (10.0 ** (ebno_db / 10.0))
    alpha_b, sig_d2_adc, sig_x2_adc, adc_ok = adc_state
    if not adc_ok:
        return {"loss_db": 30.0, "lin_db": 30.0, "nonlin_db": 0.0, "sat_db": 0.0,
                "mf_coef_db": 0.0, "vit_soft_db": 0.0,
                "per_node_var": {n: 0.0 for n in LINEAR_NODES}, "sig_n2": 1.0,
                "sat_prob": {}, "feasible": False}

    g_agc2 = (2.0 * sig_x2_adc) / (0.25 * G + sig_w2)
    # Effective channel gain after ADC Bussgang scaling alpha_b
    H2 = (alpha_b * alpha_b) * g_agc2 * (Stx * Stx) * G
    sig_z_th2 = (alpha_b * alpha_b) * g_agc2 * sig_w2 / (128.0 * At * At)
    sig_h_th2 = (127.0 / (128.0 * 128.0)) * (alpha_b * alpha_b) * g_agc2 * sig_w2 / (128.0 * Ap * Ap)
    sig_n_soft2 = R * (alpha_ma * alpha_ma) * H2 * sig_z_th2

    # Helper to read (W, F, Vmax)
    def wf(name: str) -> tuple[int, int, float]:
        w, f = int(nodes[name][0]), int(nodes[name][1])
        vmax = ((1 << (w - 1)) - 1) * math.ldexp(1.0, -f)
        return w, f, vmax

    _, F_adc, _ = wf("adc.out")
    _, F_mfin, V_mfin = wf("mf.input")
    _, F_mfcoef, _ = wf("mf.coef")
    _, F_mfprod, V_mfprod = wf("mf.product")
    _, F_mfacc, V_mfacc = wf("mf.acc")
    _, F_mfout, V_mfout = wf("mf.out")
    _, F_fngin, V_fngin = wf("finger.input")
    _, F_des, V_des = wf("finger.despread")
    _, F_racc, V_racc = wf("rake.acc")
    _, F_rsh, V_rsh = wf("rake.shift")
    _, F_rcoef, _ = wf("rake.scaleCoef")
    _, F_rsym, V_rsym = wf("rake.sym")
    _, F_pacc, V_pacc = wf("pilot.acc")
    _, F_psh, V_psh = wf("pilot.shift")
    _, F_pcoef, _ = wf("pilot.scaleCoef")
    _, F_psym, V_psym = wf("pilot.sym")
    _, F_pma, V_pma = wf("pilot.maAcc")
    _, F_hhat, V_hhat = wf("pilot.hHat")
    _, F_wgt, V_wgt = wf("rake.weighted")
    _, F_mrc, V_mrc = wf("rake.mrc")
    _, F_soft, V_soft = wf("rake.soft")

    def qvar(F: int) -> float:
        return math.ldexp(1.0, -2 * F) / 12.0

    # Propagation gains K_i to rake.soft (real variance per unit I/Q noise variance)
    K_front = R * (alpha_ma * alpha_ma) * H2 * (c_rk * c_rk / 32.0) + \
              R * (127.0 / 16384.0) * (c_pil * c_pil / 32.0) * (H2 + 2.0 * P * sig_z_th2)
    K_des   = R * (alpha_ma * alpha_ma) * H2 * (c_rk * c_rk / 64.0) + \
              R * (127.0 / 16384.0) * (c_pil * c_pil / 64.0) * (H2 + 2.0 * P * sig_z_th2)
    K_racc  = R * (alpha_ma * alpha_ma) * H2 * (c_rk * c_rk / 64.0)
    K_rsh   = R * (alpha_ma * alpha_ma) * H2 * (c_rk * c_rk)
    K_rsym  = R * (alpha_ma * alpha_ma) * H2
    K_pacc  = R * (127.0 / 16384.0) * (c_pil * c_pil / 64.0) * (H2 + 2.0 * P * sig_z_th2)
    K_psh   = R * (127.0 / 16384.0) * (c_pil * c_pil) * (H2 + 2.0 * P * sig_z_th2)
    K_psym  = R * (127.0 / 16384.0) * (H2 + 2.0 * P * sig_z_th2)
    K_hhat_white = R * (H2 + 2.0 * P * sig_z_th2)

    # Effective fractional noise per node (handling exact pass-throughs & exact ops)
    per_node_var = {}
    # 1. ADC (Bussgang distortion; note K_front already includes alpha_b^2 via H2,
    #    and sig_d2_adc is at ADC output scale, so divide by 1.0 -> matches thermal ratio!)
    per_node_var["adc.out"] = K_front * sig_d2_adc
    # 2. mf.input (direct pass-through from adc.out)
    v_mfin = max(0.0, qvar(F_mfin) - qvar(F_adc)) if F_mfin < F_adc else 0.0
    per_node_var["mf.input"] = K_front * v_mfin
    F_mfin_eff = min(F_adc, F_mfin)
    # 3. mf.product (48 taps; small taps bounded by h_k^2 * sig_mf_iq^2)
    sig_mf_iq2 = (alpha_b * alpha_b) * sig_x2_adc
    taps2 = params["_taps2"]
    if F_mfprod < (F_mfin_eff + F_mfcoef):
        qv_mp = qvar(F_mfprod)
        v_mfprod = sum(min(qv_mp, h2 * sig_mf_iq2) for h2 in taps2)
    else:
        v_mfprod = 0.0
    per_node_var["mf.product"] = K_front * v_mfprod
    F_mfprod_eff = min(F_mfprod, F_mfin_eff + F_mfcoef)
    # 4. mf.acc (48 sequential adds; same tap-wise small-signal bound)
    if F_mfacc < F_mfprod_eff:
        qv_ma = qvar(F_mfacc)
        v_mfacc = sum(min(qv_ma, h2 * sig_mf_iq2) for h2 in taps2)
    else:
        v_mfacc = 0.0
    per_node_var["mf.acc"] = K_front * v_mfacc
    F_mfacc_eff = min(F_mfacc, F_mfprod_eff)
    # 5. mf.out
    v_mfout = qvar(F_mfout) if F_mfout < F_mfacc_eff else 0.0
    per_node_var["mf.out"] = K_front * v_mfout
    F_mfout_eff = min(F_mfout, F_mfacc_eff)
    # 6. finger.input (direct pass-through from mf.out)
    v_fngin = max(0.0, qvar(F_fngin) - qvar(F_mfout_eff)) if F_fngin < F_mfout_eff else 0.0
    per_node_var["finger.input"] = K_front * v_fngin
    F_fngin_eff = min(F_mfout_eff, F_fngin)
    # 7. finger.despread
    v_des = qvar(F_des) if F_des < F_fngin_eff else 0.0
    per_node_var["finger.despread"] = K_des * v_des
    F_des_eff = min(F_des, F_fngin_eff)
    # 8. rake.acc / shift / sym (K_racc already includes 64 / 64^2 = 1/64)
    v_racc = qvar(F_racc) if F_racc < F_des_eff else 0.0
    per_node_var["rake.acc"] = K_racc * v_racc
    F_racc_eff = min(F_racc, F_des_eff)
    v_rsh = qvar(F_rsh) if F_rsh < (F_racc_eff + 6) else 0.0
    per_node_var["rake.shift"] = K_rsh * v_rsh
    F_rsh_eff = min(F_rsh, F_racc_eff + 6)
    v_rsym = qvar(F_rsym) if F_rsym < (F_rsh_eff + F_rcoef) else 0.0
    per_node_var["rake.sym"] = K_rsym * v_rsym
    F_rsym_eff = min(F_rsym, F_rsh_eff + F_rcoef)
    # 9. pilot.acc / shift / sym / maAcc / hHat (K_pacc already includes 64 / 64^2 = 1/64)
    v_pacc = qvar(F_pacc) if F_pacc < F_des_eff else 0.0
    per_node_var["pilot.acc"] = K_pacc * v_pacc
    F_pacc_eff = min(F_pacc, F_des_eff)
    v_psh = qvar(F_psh) if F_psh < (F_pacc_eff + 6) else 0.0
    per_node_var["pilot.shift"] = K_psh * v_psh
    F_psh_eff = min(F_psh, F_pacc_eff + 6)
    v_psym = qvar(F_psym) if F_psym < (F_psh_eff + F_pcoef) else 0.0
    per_node_var["pilot.sym"] = K_psym * v_psym
    F_psym_eff = min(F_psym, F_psh_eff + F_pcoef)
    # Running accumulator drift if F_pma < F_psym_eff (steady-state round cancellation)
    if F_pma < F_psym_eff:
        v_pma = (384.0 / 16384.0) * qvar(F_pma)
    else:
        v_pma = 0.0
    per_node_var["pilot.maAcc"] = K_hhat_white * v_pma
    F_pma_eff = min(F_pma, F_psym_eff)
    # pilot.hHat: blend busy-signal white regime and quasi-static MRC mismatch regime
    v_hhat = qvar(F_hhat) if F_hhat < (F_pma_eff + 7) else 0.0
    if v_hhat > 0.0:
        w_busy = sig_h_th2 / (sig_h_th2 + v_hhat)
        # Static Cauchy-Schwarz MRC mismatch: (2P - 1) * v_hhat / H2 relative to thermal SNR
        static_weight = cal["hhat_static_weight"]
        if P == 2:
            static_weight = cal.get("hhat_static_weight_qs", static_weight)
        K_hhat_static = static_weight * (2 * P - 1) * (sig_n_soft2 / max(H2, 1e-12))
        K_hhat_eff = w_busy * K_hhat_white + (1.0 - w_busy) * K_hhat_static
        per_node_var["pilot.hHat"] = K_hhat_eff * v_hhat
    else:
        per_node_var["pilot.hHat"] = 0.0
    F_hhat_eff = min(F_hhat, F_pma_eff + 7)
    # 10. rake.weighted / mrc / soft
    v_wgt = P * qvar(F_wgt) if F_wgt < (F_hhat_eff + F_rsym_eff) else 0.0
    per_node_var["rake.weighted"] = R * v_wgt
    F_wgt_eff = min(F_wgt, F_hhat_eff + F_rsym_eff)
    v_mrc = P * qvar(F_mrc) if F_mrc < F_wgt_eff else 0.0
    per_node_var["rake.mrc"] = R * v_mrc
    F_mrc_eff = min(F_mrc, F_wgt_eff)
    v_soft = max(0.0, qvar(F_soft) - qvar(F_mrc_eff)) if F_soft < F_mrc_eff else 0.0
    per_node_var["rake.soft"] = R * v_soft
    F_soft_eff = min(F_soft, F_mrc_eff)

    # Integer-bit clipping distortion on linear-path nodes (Bussgang / Gaussian tail)
    sig_adc_iq = math.sqrt(sig_x2_adc)
    sig_mf_iq = alpha_b * sig_adc_iq
    sig_des_iq = SQRT2 * sig_mf_iq
    sig_racc_iq = 8.0 * sig_des_iq  # sqrt(64) * sig_des_iq (noise-dominated)
    sig_pacc_iq = math.sqrt((64.0 * alpha_b * math.sqrt(g_agc2) * Stx * Ap * math.sqrt(G / P) * SQRT2) ** 2 / 2.0 + 64.0 * sig_des_iq ** 2)
    mu_h = alpha_ma * math.sqrt(H2 / (2.0 * P))
    sig_h = math.sqrt(sig_h_th2)
    mu_z = math.sqrt(H2 / (2.0 * P))
    sig_z = math.sqrt(sig_z_th2)
    mu_wgt = alpha_ma * H2 / P
    sig_wgt = math.sqrt(sig_n_soft2 / P)
    mu_soft = alpha_ma * H2
    sig_soft = math.sqrt(sig_n_soft2)

    clip_specs = [
        ("mf.input",        0.0,          sig_mf_iq,         V_mfin,   K_front),
        ("mf.product",      0.0,          0.42 * sig_mf_iq,  V_mfprod, 4.0 * K_front),
        ("mf.acc",          0.0,          1.15 * sig_mf_iq,  V_mfacc,  2.0 * K_front),
        ("mf.out",          0.0,          sig_mf_iq,         V_mfout,  K_front),
        ("finger.input",    0.0,          sig_mf_iq,         V_fngin,  K_front),
        ("finger.despread", 0.0,          sig_des_iq,        V_des,    K_des),
        ("rake.acc",        0.0,          sig_racc_iq,       V_racc,   K_rsh / 4096.0),
        ("rake.shift",      0.0,          sig_racc_iq/64.0,  V_rsh,    K_rsh),
        ("rake.sym",        mu_z,         sig_z,             V_rsym,   K_rsym),
        ("pilot.acc",       0.0,          sig_pacc_iq,       V_pacc,   K_psh / 4096.0),
        ("pilot.shift",     0.0,          sig_pacc_iq/64.0,  V_psh,    K_psh),
        ("pilot.sym",       mu_h,         math.sqrt(128.0)*sig_h, V_psym, K_psym),
        ("pilot.maAcc",     127.0 * mu_h, 127.0 * sig_h,     V_pma,    K_hhat_white / 16384.0),
        ("pilot.hHat",      mu_h,         sig_h,             V_hhat,   K_hhat_white),
        ("rake.weighted",   mu_wgt,       sig_wgt,           V_wgt,    float(P)),
        ("rake.mrc",        mu_soft,      sig_soft,          V_mrc,    1.0),
        ("rake.soft",       mu_soft,      sig_soft,          V_soft,   1.0),
    ]

    sat_prob = {}
    sat_var_tot = 0.0
    sat_gain = cal["sat_clip_gain"]
    for nd, mu_n, sg_n, vmax_n, k_n in clip_specs:
        ps, vc = _clip_gauss_var(mu_n, sg_n, vmax_n, centered=(P > 1))
        sat_prob[nd] = ps
        if vc > 0.0:
            sat_var_tot += sat_gain * k_n * vc
            per_node_var[nd] += sat_gain * k_n * vc

    # Asymmetric round-half-to-+inf (floor(x+0.5)) DC bias on Walsh-0 pilot & rake.acc:
    # A k-bit truncation (F_in -> F_out, k >= 1) adds mean +2^(-F_in)/2 per real/imag op.
    b_chip_des = 0.5 * math.ldexp(1.0, -F_fngin_eff) if F_des < F_fngin_eff else 0.0
    b_chip_pacc = 0.5 * math.ldexp(1.0, -F_des_eff) if F_pacc < F_des_eff else 0.0
    b_h0 = alpha_ma * c_pil * (b_chip_des + b_chip_pacc)
    if P == 1:
        # AWGN has a real channel coefficient. Positive pilot overload adds a
        # coherent gain error that persists through the moving average.
        pilot_mean = SQRT2 * Ap * math.sqrt(H2)
        loss_acc = c_pil * _positive_overload(64.0 * pilot_mean, sig_racc_iq, V_pacc) / 64.0
        loss_shift = c_pil * _positive_overload(
            pilot_mean - loss_acc / c_pil, sig_racc_iq / 64.0, V_psh)
        ma_mean = 128.0 * (alpha_ma * (math.sqrt(H2) - loss_acc - loss_shift) + b_h0)
        ma_sigma = 128.0 * sig_h
        # Clipping a rolling sum can leave an offset after the input recedes.
        history = cal.get("awgn_pilot_ma_history_sigma", 2.5)
        loss_ma = max(0.0, ma_mean + history * ma_sigma - V_pma) / 128.0
        sat_prob["pilot.maAcc"] = max(
            sat_prob["pilot.maAcc"], _norm_sf((V_pma - ma_mean) / ma_sigma))
        for node, error in (("pilot.acc", alpha_ma * loss_acc),
                            ("pilot.shift", alpha_ma * loss_shift),
                            ("pilot.maAcc", loss_ma)):
            value = sat_gain * K_hhat_white * error ** 2
            if node == "pilot.maAcc":
                target = cfg.get("agc", {}).get("targetPower", 1.0)
                measured_peak = params["node_ref_peaks"][node]["awgn"] * math.sqrt(target)
                if V_pma < measured_peak:
                    bound_db = cal.get("awgn_pilot_ma_clip_floor_db", 0.0)
                    value = max(value, sig_n_soft2 * math.expm1(math.log(10.0) * bound_db / 10.0))
            sat_var_tot += value
            per_node_var[node] += value
    if b_h0 > 0.0:
        # Constant complex DC bias b_h = b_h0*(1+j) on each finger's hHat:
        # Extra noise variance at rake.soft = R * (2*P*b_h0^2) * sig_z_th2 (exact E[|b_h|^2] = 2*b_h0^2 per finger).
        var_h_bias = R * (2.0 * P * b_h0 * b_h0) * sig_z_th2 * (1.0 + 0.5 / P)
        if b_chip_des > 0.0:
            per_node_var["finger.despread"] += var_h_bias * (b_chip_des / (b_chip_des + b_chip_pacc))
        if b_chip_pacc > 0.0:
            per_node_var["pilot.acc"] += var_h_bias * (b_chip_pacc / (b_chip_des + b_chip_pacc))

    # Traffic rake.acc DC bias (after Walsh-1, 64 sequential adds -> DC offset in zTraffic & rake.soft)
    b_racc = 0.5 * math.ldexp(1.0, -F_des_eff) if F_racc < F_des_eff else 0.0
    if b_racc > 0.0:
        b_z0 = c_rk * b_racc
        h_eff_norm = math.sqrt(H2 + 2.0 * P * b_h0 * b_h0)
        b_soft = alpha_ma * h_eff_norm * SQRT2 * b_z0
        # DC offset adds variance b_soft^2 to Viterbi decision variable
        per_node_var["rake.acc"] += b_soft * b_soft

    # Pilot symbol deadzone loss when Delta_psym exceeds pilot signal amplitude
    psym_dz_db = _deadzone_pilot_loss_db(math.sqrt(H2 / P), math.sqrt(128.0) * sig_h, F_psym, P) if F_psym < (F_psh_eff + F_pcoef) else 0.0
    if psym_dz_db > 0.0:
        # Convert deadzone loss to equivalent variance for clean per-node attribution
        per_node_var["pilot.sym"] += sig_n_soft2 * (10.0 ** (psym_dz_db / 10.0) - 1.0)

    lin_var_tot = sum(per_node_var.values())
    lin_loss_db = 10.0 * math.log10(1.0 + max(0.0, lin_var_tot - sat_var_tot) / sig_n_soft2)
    sat_loss_db = 10.0 * math.log10(1.0 + sat_var_tot / (sig_n_soft2 + max(0.0, lin_var_tot - sat_var_tot)))

    # Nonlinear terms: MF coef mismatch + ISI, Viterbi soft quantization
    mm_db, d_isi = mf_state
    isi_db = 10.0 * math.log10(1.0 + (G * d_isi) / sig_w2)
    mf_tot_db = mm_db + isi_db

    # Effective soft scale includes hHat magnitude inflation from DC bias b_h0
    h_scale_infl = math.sqrt(1.0 + (2.0 * P * b_h0 * b_h0) / max(H2, 1e-12))
    mu_decoder = mu_soft * scale_ratio * h_scale_infl
    sig_decoder = math.sqrt(sig_n_soft2 + lin_var_tot) * scale_ratio * h_scale_infl
    shift = int(vit["shift"])
    vit_soft_db = cal["vit_soft_gain"] * _vit_soft_loss_db(
        mu_decoder, sig_decoder, int(vit["q"]), shift
    )
    if sig_decoder > 0.0:
        # Dyadic Rake and Viterbi quantizers share lattice residues. The
        # Viterbi midpoint is half-integral and its subtraction reverses the
        # tie bias in signed soft units. Combine signed offsets before squaring.
        delta_vit = math.ldexp(1.0, -shift)
        shared_step = math.ldexp(1.0, -max(shift, F_soft_eff))
        dc_mrc = P * math.ldexp(0.5, -F_wgt_eff) if F_mrc < F_wgt_eff else 0.0
        dc_soft = math.ldexp(0.5, -F_mrc_eff) if F_soft < F_mrc_eff else 0.0
        dc_shift = 0.0
        if P == 1 and F_rsh < F_racc_eff + 6:
            dc_shift = (alpha_ma * math.sqrt(H2) + 2 * b_h0) * c_rk * math.ldexp(
                0.5, -(F_racc_eff + 6)
            )
        net_bias = dc_mrc + dc_soft + dc_shift - 0.5 * shared_step
        rail = 0.5 * ((1 << int(vit["q"])) - 1) * delta_vit
        central_mass = max(0.0, _norm_cdf((rail - mu_decoder) / sig_decoder)
                           - _norm_cdf((-rail - mu_decoder) / sig_decoder))
        correction = central_mass * (net_bias * net_bias - shared_step ** 2 / 12.0)
        vit_soft_db = max(0.0, vit_soft_db + 10.0 * math.log1p(
            correction / (sig_decoder ** 2 + delta_vit ** 2 / 12.0)
        ) / math.log(10.0))

    total_db = lin_loss_db + sat_loss_db + mf_tot_db + vit_soft_db
    return {
        "loss_db": total_db,
        "lin_db": lin_loss_db,
        "nonlin_db": mf_tot_db + vit_soft_db,
        "sat_db": sat_loss_db,
        "mf_coef_db": mf_tot_db,
        "vit_soft_db": vit_soft_db,
        "per_node_var": per_node_var,
        "sig_n2": sig_n_soft2,
        "sat_prob": sat_prob,
        "feasible": True,
    }


def _finite_number(value):
    return type(value) in (int, float) and -math.inf < value < math.inf


def _in_interval(value, limits):
    return _finite_number(value) and limits[0] <= value <= limits[1]


def _valid_integer(value, limits):
    return _in_interval(value, limits) and value == int(value)


def _valid_width(fmt):
    return (isinstance(fmt, (list, tuple)) and len(fmt) == 2
            and _valid_integer(fmt[0], (1, 53)) and _valid_integer(fmt[1], (0, 52)))


def _invalid_result(name, warnings):
    scenarios = {key: dict(total_loss_db=30.0, linear_loss_db=0.0, nonlin_loss_db=0.0,
                           sat_loss_db=0.0, feasible=False, per_node_db={}, sat_prob={},
                           sat_margin_bits={}, sat_flags={}) for key in SCENARIOS}
    return dict(name=name, max_loss_db=30.0, feasible=False, pilot_sym_qs_estimate="unavailable",
                vit_branch_width_exact=0, vit_metric_width_exact=0, vit_metric_width_observed=0,
                vit_metric_width_bound=0, scenarios=scenarios, warnings=warnings)


def _configuration_checks(cfg, params):
    """Validate formats before bit arithmetic and report the measured-range checks."""
    nodes = cfg.get("nodes")
    vit = cfg.get("vit")
    agc = cfg.get("agc", {})
    warnings = [f"invalid_config:{name}" for name, section in
                (("nodes", nodes), ("vit", vit), ("agc", agc)) if not isinstance(section, dict)]
    if warnings:
        return False, warnings, {}, 0

    agc = AGC_DEFAULTS | agc
    depth = vit.get("depth")
    if depth is None:
        depth = 192
    for name in ALL_NODES:
        if not _valid_width(nodes.get(name)):
            warnings.append(f"invalid_width:{name}")
    if any(key not in ALL_NODES and not _valid_width(fmt) for key, fmt in nodes.items()):
        warnings.append("invalid_width:extra_node")

    values = {f"agc.{key}": agc[key] for key in AGC_DEFAULTS}
    values.update({f"vit.{key}": vit.get(key) for key in VIT_LIMITS if key != "depth"})
    values.update({"vit.depth": depth, "vit.scale": vit.get("scale", 1)})
    for key, limits in VIT_LIMITS.items():
        if not _valid_integer(values[f"vit.{key}"], limits):
            warnings.append(f"invalid_config:vit.{key}")
    if not _in_interval(agc["targetPower"], (0, 2.0 ** 104)) or agc["targetPower"] == 0:
        # No supported ADC can deliver more than 2 * (2^52)^2 units of power.
        warnings.append("invalid_config:agc.targetPower")
    parseable = not warnings

    for key, limits in params["validated_scalar_ranges"].items():
        if not _in_interval(values[key], limits):
            warnings.append(f"outside_validated_range:{key}")
    for name, limits in params["validated_node_ranges"].items():
        inside = False
        if _valid_width(nodes.get(name)):
            w, f = nodes[name]
            inside = (_in_interval(w, limits["W"]) and _in_interval(f, limits["F"])
                      and _in_interval(w - f - 1, limits["I"]))
        if not inside:
            warnings.append(f"outside_validated_range:{name}")
    if vit.get("normalization", "minimum") != "minimum":
        warnings.append("outside_validated_range:vit.normalization")
    if parseable and len({nodes[name][1] for name in
                          ("agc.acc", "agc.threshLo", "agc.threshHi")}) != 1:
        warnings.append("hardware_mismatch:agc.threshold_binary_point")
    return parseable, warnings, agc, depth


def _static_limits(nodes, params, p_target, c_pil, c_rake):
    """Check the RTL's unclipped integer codes for each generated constant."""
    block_power = AGC_DEFAULTS["blockSamples"] * p_target
    step_db = AGC_DEFAULTS["stepDb"]
    c_half_rate = INV_SQRT2 / (params["phy"]["traffic_amp"] / SQRT2)
    constants = {"agc.threshLo": (block_power * 10 ** (-step_db / 20),),
                 "agc.threshHi": (block_power * 10 ** (+step_db / 20),),
                 "mf.coef": params["_taps"], "pilot.scaleCoef": (c_pil,),
                 "rake.scaleCoef": (c_rake, c_half_rate, c_rake * 2)}
    peaks = {}
    flags = {}
    warnings = []
    threshold_codes = []
    for name, values in constants.items():
        w, f = map(int, nodes[name])
        rail = 1 << (w - 1)
        codes = [_rounded_code(value, f) for value in values]
        peaks[name] = max(map(abs, values))
        flags[name] = any(code < -rail or code >= rail for code in codes)
        if flags[name]:
            warnings.append(f"static_saturation:{name}")
        if not any(codes) or (name == "rake.scaleCoef" and 0 in codes):
            warnings.append(f"zero_constant:{name}")
        if name.startswith("agc."):
            threshold_codes.append(math.ldexp(min(codes[0], rail - 1), -f))
    if threshold_codes[0] >= threshold_codes[1]:
        warnings.append("agc_thresholds_collapsed")
    w, f = map(int, nodes["agc.acc"])
    high_code = _rounded_code(constants["agc.threshHi"][0], f)
    if high_code >= (1 << (w - 1)) - 1:
        flags["agc.acc"] = True
        warnings.append("agc_threshold_unreachable:agc.acc")

    # Even maximum ADC samples must be able to drive the upper comparison.
    # Quantize both rails through the detector before bounding the square.
    adc_w, adc_f = map(int, nodes["adc.out"])
    adc_rail = 1 << (adc_w - 1)
    det_w, det_f = map(int, nodes["agc.detector"])
    det_peak = max(abs(_fx_quant_val(math.ldexp(code, -adc_f), det_w, det_f))
                   for code in (-adc_rail, adc_rail - 1))
    max_power = 2 * det_peak ** 2
    sq_w, sq_f = map(int, nodes["agc.sq"])
    max_square_output = _fx_quant_val(max_power, sq_w, sq_f)
    block = AGC_DEFAULTS["blockSamples"]
    det_rail = math.ldexp((1 << (det_w - 1)) - 1, -det_f)
    sq_rail = math.ldexp((1 << (sq_w - 1)) - 1, -sq_f)
    # One clipped component/sample must itself certify the high block decision.
    # Every other sample adds nonnegative power in the accumulator binary point.
    det_rail_power = _fx_quant_val(det_rail ** 2, sq_w, sq_f)
    if (_rounded_code(det_rail_power, f) <= high_code
            or block * _rounded_code(max_power, f) < high_code):
        warnings.append("agc_threshold_unreachable:agc.detector")
    if (_rounded_code(sq_rail, f) <= high_code
            or block * _rounded_code(max_square_output, f) < high_code):
        warnings.append("agc_threshold_unreachable:agc.sq")
    return peaks, flags, warnings


def _repetition_warnings(nodes):
    warnings = []
    w_rep, f_rep = map(int, nodes["rake.repAcc"])
    w_soft, f_soft = map(int, nodes["rake.soft"])
    if f_rep < f_soft:
        warnings.append("rate_only_precision:rake.repAcc")
    if w_rep - f_rep < w_soft - f_soft:
        warnings.append("rate_only_headroom:rake.repAcc")
    return warnings


def _normalized_rail(fmt, node, target):
    w, f = map(int, fmt)
    return math.ldexp((1 << (w - 1)) - 1, -f) / (
        target if node in POWER_NODES else math.sqrt(target))


def _search_saturation(nodes, params, target, awgn_flags, qs_flags):
    """Use the measured upper envelope inside the Searcher saturation ladder."""
    search = [node for node in params["decision_bounds"] if node.startswith("search.")]
    if not any(awgn_flags[node] or qs_flags[node] for node in search):
        return True, (0.0, 0.0, 0.0)
    rails = {node: _normalized_rail(nodes[node], node, target) for node in search}
    for profile in params["search_saturation_profiles"]:
        if all(rails[node] >= rail and nodes[node][1] >= profile["min_fraction"]
               for node, rail in profile["rails"].items()):
            awgn, qs = profile["upper_db"]
            return True, (awgn, qs, max(awgn, qs))
    return False, (0.0, 0.0, 0.0)


def evaluate_noise_model(width_table: dict | str | Path, params_path: Path = PARAMS_JSON) -> dict:
    """Evaluate theory-based Eb/N0 loss model across AWGN 9600, QS [2,7], and QS [2,7.5]."""
    if isinstance(width_table, (str, Path)):
        try:
            cfg = json.loads(Path(width_table).read_text())
        except (OSError, ValueError):
            return _invalid_result("custom", ["invalid_config:table"])
    else:
        cfg = width_table
    params = _load_params(params_path)
    if not isinstance(cfg, dict):
        return _invalid_result("custom", ["invalid_config:table"])
    name = cfg.get("name", "custom")
    if not isinstance(name, str):
        name = "custom"
    parseable, warnings, agc, depth_vit = _configuration_checks(cfg, params)
    if not parseable:
        return _invalid_result(name, warnings)
    nodes = cfg["nodes"]
    vit = cfg["vit"]
    p_target = agc["targetPower"]
    op = params["operating_points"]
    cal = params["calibration"]
    phy = params["phy"]

    # Shared ADC Bussgang & MF coefficient mismatch
    w_adc, f_adc = int(nodes["adc.out"][0]), int(nodes["adc.out"][1])
    adc_state = _bussgang_adc(w_adc, f_adc, p_target)

    w_mc, f_mc = int(nodes["mf.coef"][0]), int(nodes["mf.coef"][1])
    mf_state = _mf_coef_loss(w_mc, f_mc, params)

    # Scale coefficient ratio (affects soft amplitude into Viterbi)
    Ap = 10.0 ** (phy["pilot_amp_db"] / 20.0)
    c_pil_ideal = INV_SQRT2 / Ap
    c_rk_ideal = INV_SQRT2 / phy["traffic_amp"]
    c_pil_q = _fx_quant_val(c_pil_ideal, int(nodes["pilot.scaleCoef"][0]), int(nodes["pilot.scaleCoef"][1]))
    c_rk_q = _fx_quant_val(c_rk_ideal, int(nodes["rake.scaleCoef"][0]), int(nodes["rake.scaleCoef"][1]))
    scale_ratio = (c_pil_q / c_pil_ideal) * (c_rk_q / c_rk_ideal)

    # Structural / decision-path feasibility checks
    constant_peaks, constant_flags, static_warnings = _static_limits(
        nodes, params, p_target, c_pil_ideal, c_rk_ideal)
    warnings.extend(static_warnings)
    warnings.extend(_repetition_warnings(nodes))
    struct_feasible = not warnings
    rails = {node: _normalized_rail(nodes[node], node, p_target)
             for node in params["datapath_clip_rails"]}
    clip_ok = {}
    for index, scenario in enumerate(SCENARIOS):
        exceeded = [node for node, rail in rails.items()
                    if rail < params["datapath_clip_rails"][node][min(index, 1)]]
        warnings.extend(f"outside_validated_range:saturation:{scenario}:{node}" for node in exceeded)
        clip_ok[scenario] = not exceeded
    if not adc_state[3]:
        struct_feasible = False
        warnings.append("adc.out: targetPower exceeds ADC full-scale capacity")
    if scale_ratio <= 0.1:
        struct_feasible = False
        warnings.append("scaleCoef: pilot.scaleCoef or rake.scaleCoef quantized to near zero")
    q_vit = int(vit["q"])
    bw_vit = int(vit["branchWidth"])
    mw_vit = int(vit["metricWidth"])
    branch_width_exact = q_vit + 1
    # The minimum-normalized spread is at most 2L per step over eight
    # trellis stages. An unnormalized ACS candidate adds one more branch.
    metric_width_exact = (18 * ((1 << q_vit) - 1)).bit_length()
    metric_cell = f"q{q_vit}_s{int(vit['shift'])}"
    metric_width_empirical = cal.get("vit_metric_width_observed", {}).get(metric_cell, 0)
    metric_width_bound = metric_width_empirical or metric_width_exact
    if bw_vit < q_vit + 1:
        struct_feasible = False
        warnings.append(f"vit.branchWidth ({bw_vit}) < vit.q + 1 ({q_vit + 1})")
    mw_loss_db = 0.0
    if mw_vit < metric_width_bound:
        struct_feasible = False
        warnings.append(f"vit.metricWidth ({mw_vit}) below required bound {metric_width_bound}")
    if int(nodes["pilot.maAcc"][1]) < int(nodes["pilot.sym"][1]):
        warnings.append("pilot.maAcc F < pilot.sym F: running accumulator drift")
    pilot_fraction = int(nodes["pilot.sym"][1])
    pilot_qs_estimate = "nominal"
    if pilot_fraction <= 1:
        pilot_qs_estimate = "deep_dead_zone"
        struct_feasible = False
        warnings.append("pilot_dead_zone:pilot.sym")
    elif pilot_fraction == 2:
        pilot_qs_estimate = "conservative_upper_estimate"

    # Decision-block bounds check (AGC & Searcher)
    dec_feasible = True
    tight_search = True
    for nd, bnd in params["decision_bounds"].items():
        w_n, f_n = int(nodes[nd][0]), int(nodes[nd][1])
        i_n = w_n - f_n - 1
        if f_n < bnd["min_F"]:
            dec_feasible = False
            warnings.append(f"outside_validated_range:fraction:{nd}")
        if nd.startswith("search.") and (i_n < bnd["min_I"] or f_n != bnd["min_F"]):
            tight_search = False

    # Saturation margin bits vs extended range peaks
    def calc_margins(scen_key: str) -> tuple[dict, dict]:
        margins = {}
        flags = {}
        ref_key = "awgn" if scen_key == "awgn_9600" else "qs"
        for nd in ALL_NODES:
            w_n, f_n = int(nodes[nd][0]), int(nodes[nd][1])
            vmax = ((1 << (w_n - 1)) - 1) * math.ldexp(1.0, -f_n)
            pk = params["node_ref_peaks"][nd][ref_key]
            # Scale peak with sqrt(p_target) for AGC-regulated nodes
            if nd in constant_peaks:
                pk = constant_peaks[nd]
            else:
                if nd in POWER_NODES:
                    pk = pk * p_target
                else:
                    pk = pk * math.sqrt(p_target)
            m_bits = math.log2(max(vmax, 1e-12) / max(pk, 1e-12))
            margins[nd] = round(m_bits, 3)
            flags[nd] = constant_flags.get(nd, m_bits < 0.0)
            if nd == "agc.acc":
                flags[nd] = flags[nd] or m_bits < 0.0
        return margins, flags

    awgn_margins, awgn_flags = calc_margins("awgn_9600")
    qs_margins, qs_flags = calc_margins("qs_2_7")
    search_ok, search_bounds = _search_saturation(nodes, params, p_target, awgn_flags, qs_flags)
    if not search_ok:
        warnings.append("outside_validated_range:search.saturation")
    decision_ok = dec_feasible and search_ok

    # --- 1. AWGN 9600 ---
    pt_awgn = _eval_channel_point(
        cfg, params, 1.0, 1, op["awgn_9600_ebno_db"], adc_state, mf_state, scale_ratio
    )
    depth_awgn_db = _interp_vit_depth(depth_vit, False, params)
    awgn_tot = pt_awgn["loss_db"] + depth_awgn_db + mw_loss_db + search_bounds[0]
    awgn_per_node = {
        nd: round(10.0 * math.log10(1.0 + pt_awgn["per_node_var"][nd] / pt_awgn["sig_n2"]), 5)
        for nd in LINEAR_NODES
    }
    awgn_per_node["mf.coef"] = round(pt_awgn["mf_coef_db"], 5)
    awgn_per_node["vit.soft"] = round(pt_awgn["vit_soft_db"], 5)
    awgn_per_node["vit.depth"] = round(depth_awgn_db, 5)
    awgn_per_node["vit.metricWidth"] = round(mw_loss_db, 5)
    awgn_per_node["search.lock"] = round(search_bounds[0], 5)
    awgn_feas = struct_feasible and decision_ok and pt_awgn["feasible"] and clip_ok["awgn_9600"]

    scenarios_out = {
        "awgn_9600": {
            "total_loss_db": round(awgn_tot, 5),
            "linear_loss_db": round(pt_awgn["lin_db"], 5),
            "nonlin_loss_db": round(pt_awgn["nonlin_db"] + depth_awgn_db + mw_loss_db + search_bounds[0], 5),
            "sat_loss_db": round(pt_awgn["sat_db"], 5),
            "feasible": awgn_feas,
            "per_node_db": awgn_per_node,
            "sat_prob": {k: round(v, 6) for k, v in pt_awgn["sat_prob"].items()},
            "sat_margin_bits": awgn_margins,
            "sat_flags": awgn_flags,
        }
    }

    # --- 2 & 3. QS [2, 7] and QS [2, 7.5] ---
    depth_qs_db = _interp_vit_depth(depth_vit, True, params)

    for index, scen_name in enumerate(SCENARIOS[1:], 1):
        eb0, d_off = op[scen_name + "_ebno_db"], op[scen_name + "_offset_db"]
        cdf_lo, points = params["_qs_quadrature"][scen_name]
        ber_float = 0.5 * cdf_lo
        ber_fx = 0.5 * cdf_lo
        ber_lin = 0.5 * cdf_lo
        ber_sat = 0.5 * cdf_lo
        sens_sum = 0.0
        node_sens = {nd: 0.0 for nd in LINEAR_NODES}
        node_sens["mf.coef"] = 0.0
        node_sens["vit.soft"] = 0.0
        max_sat_prob = {nd: 0.0 for nd in LINEAR_NODES}

        for g_db, g_lin, w_pt in points:
            b_fl = _interp_awgn_ber(g_db - d_off, params)
            ber_float += w_pt * b_fl

            pt = _eval_channel_point(cfg, params, g_lin, 2, eb0, adc_state, mf_state, scale_ratio)
            loss_pt = pt["loss_db"] + depth_qs_db + mw_loss_db
            ber_fx += w_pt * _interp_awgn_ber(g_db - d_off - loss_pt, params)
            ber_lin += w_pt * _interp_awgn_ber(g_db - d_off - pt["lin_db"], params)
            ber_sat += w_pt * _interp_awgn_ber(g_db - d_off - pt["sat_db"], params)

            # Sensitivity weight for per-node attribution
            b_m = _interp_awgn_ber(g_db - d_off - 0.1, params)
            b_p = _interp_awgn_ber(g_db - d_off + 0.1, params)
            s_wt = w_pt * max(0.0, (b_m - b_p) / 0.2)
            sens_sum += s_wt
            for nd in LINEAR_NODES:
                nd_db = 10.0 * math.log10(1.0 + pt["per_node_var"][nd] / pt["sig_n2"])
                node_sens[nd] += s_wt * nd_db
            node_sens["mf.coef"] += s_wt * pt["mf_coef_db"]
            node_sens["vit.soft"] += s_wt * pt["vit_soft_db"]
            for nd, ps in pt["sat_prob"].items():
                if ps > max_sat_prob.get(nd, 0.0):
                    max_sat_prob[nd] = ps

        # Convert BER ratio to exact dB shift using local QS slope (exact inversion via log-ratio)
        # Note: in Rayleigh, BER ~ C * 10^(-s * EbNo / 10), so ln(BER_fx / BER_fl) / slope_qs is very accurate!
        slope_qs = op["qs_slope_per_db"]
        search_loss_db = 0.0
        if tight_search and scen_name == "qs_2_7":
            # The narrow Searcher changes finger assignments in borderline calls.
            # Its measured excess BER is relative to the wide reference.
            search_ber = ber_float * cal.get("search_tight_qs27_ber_ratio", 0.0)
            search_loss_db = math.log1p(search_ber / max(ber_fx, 1e-12)) / slope_qs
            ber_fx += search_ber
        search_loss_db += search_bounds[index]
        tot_qs_db = max(0.0, math.log(max(ber_fx, 1e-12) / max(ber_float, 1e-12)) / slope_qs) + search_bounds[index]
        lin_qs_db = max(0.0, math.log(max(ber_lin, 1e-12) / max(ber_float, 1e-12)) / slope_qs)
        sat_qs_db = max(0.0, math.log(max(ber_sat, 1e-12) / max(ber_float, 1e-12)) / slope_qs)
        nonlin_qs_db = max(0.0, tot_qs_db - lin_qs_db - sat_qs_db)

        per_node_qs = {}
        denom = max(sens_sum, 1e-12)
        for nd in LINEAR_NODES:
            per_node_qs[nd] = round(node_sens[nd] / denom, 5)
        per_node_qs["mf.coef"] = round(node_sens["mf.coef"] / denom, 5)
        per_node_qs["vit.soft"] = round(node_sens["vit.soft"] / denom, 5)
        per_node_qs["vit.depth"] = round(depth_qs_db, 5)
        per_node_qs["vit.metricWidth"] = round(mw_loss_db, 5)
        per_node_qs["search.lock"] = round(search_loss_db, 5)

        qs_feas = struct_feasible and decision_ok and adc_state[3] and clip_ok[scen_name]

        scenarios_out[scen_name] = {
            "total_loss_db": round(tot_qs_db, 5),
            "linear_loss_db": round(lin_qs_db, 5),
            "nonlin_loss_db": round(nonlin_qs_db, 5),
            "sat_loss_db": round(sat_qs_db, 5),
            "feasible": qs_feas,
            "per_node_db": per_node_qs,
            "sat_prob": {k: round(v, 6) for k, v in max_sat_prob.items()},
            "sat_margin_bits": qs_margins,
            "sat_flags": qs_flags,
        }

    max_loss = max(s["total_loss_db"] for s in scenarios_out.values())
    all_feas = all(s["feasible"] for s in scenarios_out.values())
    return {
        "name": name,
        "max_loss_db": round(max_loss, 5),
        "feasible": all_feas,
        "pilot_sym_qs_estimate": pilot_qs_estimate,
        "vit_branch_width_exact": branch_width_exact,
        "vit_metric_width_exact": metric_width_exact,
        "vit_metric_width_observed": metric_width_empirical,
        "vit_metric_width_bound": metric_width_bound,
        "scenarios": scenarios_out,
        "warnings": warnings,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("width_json", type=Path)
    args = parser.parse_args()
    print(json.dumps(evaluate_noise_model(args.width_json), indent=2))


if __name__ == "__main__":
    main()
