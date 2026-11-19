#!/usr/bin/env python3
"""Closed-form uncoded BPSK BER: AWGN vs. Rayleigh vs. 2-branch MRC.

Output: docs/pic/rayleigh-ber.png
x axis is the TOTAL average Eb/N0 summed over both paths, so the 2-path curves
split the same energy between paths (fair comparison for a Rake receiver).
  - AWGN:                 Pb = Q(sqrt(2*g))
  - Rayleigh, 1 path:     Pb = (1 - sqrt(g/(1+g))) / 2
  - 2-path MRC, distinct: Pb = 1/2 * sum_k pi_k * (1 - sqrt(g_k/(1+g_k))),
                          pi_k = g_k / (g_k - g_j)          (Proakis)
  - 2-path MRC, equal:    Pb = p^2 * (1 + 2(1-p)),  p = (1 - sqrt(g_c/(1+g_c))) / 2
Assumes perfect channel knowledge and independent paths.

Usage: python3 scripts/plot_rayleigh_ber.py   (needs numpy + matplotlib)
"""
from math import erfc
from pathlib import Path

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt
import numpy as np

INK, MUTED, GRID = "#173042", "#5b6b75", "#d9dee2"


def mu(g):
    return np.sqrt(g / (1 + g))


def ber_awgn(g):
    return 0.5 * np.vectorize(erfc)(np.sqrt(g))


def ber_rayleigh(g):
    return 0.5 * (1 - mu(g))


def ber_mrc2_equal(g_total):
    gc = g_total / 2
    p = 0.5 * (1 - mu(gc))
    return p**2 * (1 + 2 * (1 - p))


def ber_mrc2_distinct(g_total, ratio):
    g1 = g_total / (1 + ratio)
    g2 = g_total * ratio / (1 + ratio)
    pi1, pi2 = g1 / (g1 - g2), g2 / (g2 - g1)
    return 0.5 * (pi1 * (1 - mu(g1)) + pi2 * (1 - mu(g2)))


def crossing(x_db, y, target=1e-3):
    """Eb/N0 [dB] where a monotone BER curve crosses `target` (log interpolation)."""
    ly = np.log10(np.maximum(y, 1e-300))
    return float(np.interp(np.log10(target), ly[::-1], x_db[::-1]))


def main():
    out = Path(__file__).resolve().parent.parent / "docs" / "pic" / "rayleigh-ber.png"
    x_db = np.linspace(0, 35, 701)
    g = 10 ** (x_db / 10)
    curves = [
        ("AWGN", ber_awgn(g), "#3f525d", "-"),
        ("Rayleigh, 1 path", ber_rayleigh(g), "#c0503a", "-"),
        ("Rayleigh, 2-path MRC, power 1 : 0.36", ber_mrc2_distinct(g, 0.36), "#1f9a7a", "--"),
        ("Rayleigh, 2-path MRC, equal power", ber_mrc2_equal(g), "#2a6fa8", "-"),
    ]
    fig, ax = plt.subplots(figsize=(8.5, 5.6))
    for name, y, color, ls in curves:
        ax.semilogy(x_db, y, color=color, ls=ls, lw=2, label=name)
        xc = crossing(x_db, y)
        print(f"{name:40s} BER=1e-3 at {xc:5.2f} dB")
    ax.axhline(1e-3, color=MUTED, lw=1, ls=":")
    ax.text(34.5, 1.15e-3, "BER = 1e-3", ha="right", va="bottom", fontsize=9, color=MUTED)
    ax.set_xlim(0, 35)
    ax.set_ylim(1e-6, 0.5)
    ax.set_xlabel("total average Eb/N0 [dB]  (summed over paths)", color=INK)
    ax.set_ylabel("BER (uncoded BPSK, ideal channel estimate)", color=INK)
    ax.grid(True, which="major", color=GRID, lw=0.8)
    ax.tick_params(colors=MUTED, labelcolor=INK)
    for s in ("top", "right"):
        ax.spines[s].set_visible(False)
    for s in ("left", "bottom"):
        ax.spines[s].set_color(MUTED)
    ax.legend(loc="upper right", frameon=False, fontsize=10, labelcolor=INK)
    fig.tight_layout()
    fig.savefig(out, dpi=150, facecolor="white")
    print(f"wrote {out}")


if __name__ == "__main__":
    main()
