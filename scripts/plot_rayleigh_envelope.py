#!/usr/bin/env python3
"""Plot a sum-of-sinusoids (Jakes/Clarke) Rayleigh fading envelope at 800 MHz.

Output: docs/pic/rayleigh-envelope.png
One random realization (fixed seed) is shown at 8 km/h and 30 km/h. The same
arrival angles and phases are used for both speeds, so the 30 km/h trace is
the same spatial fading pattern traversed 3.75x faster.

Usage: python3 scripts/plot_rayleigh_envelope.py   (needs numpy + matplotlib)
"""
from pathlib import Path

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt
import numpy as np

FC = 800e6               # carrier frequency [Hz]
LAM = 3e8 / FC           # wavelength [m] = 0.375
N_SIN = 64               # number of scattered rays
SEED = 3                 # fixed realization
T_END = 0.2              # 200 ms
DT = 5e-5                # 50 us time step
SPEEDS = (8, 30)         # km/h
COLORS = ("#2a6fa8", "#c0503a")
INK, MUTED, GRID = "#173042", "#5b6b75", "#d9dee2"


def rayleigh_gain(t, fd, rng_seed):
    """Complex gain h(t) with E|h|^2 = 1 from N_SIN rays with random angles/phases."""
    rng = np.random.default_rng(rng_seed)
    alpha = rng.uniform(0, 2 * np.pi, N_SIN)
    phi = rng.uniform(0, 2 * np.pi, N_SIN)
    arg = 2 * np.pi * fd * np.outer(t, np.cos(alpha)) + phi
    return np.exp(1j * arg).sum(axis=1) / np.sqrt(N_SIN)


def main():
    out = Path(__file__).resolve().parent.parent / "docs" / "pic" / "rayleigh-envelope.png"
    t = np.arange(0, T_END, DT)
    fig, axes = plt.subplots(2, 1, figsize=(10, 5.6), sharex=True, sharey=True)
    for ax, v, color in zip(axes, SPEEDS, COLORS):
        fd = v / 3.6 / LAM
        tc = 0.423 / fd
        p_db = 20 * np.log10(np.abs(rayleigh_gain(t, fd, SEED)))
        for k in range(0, int(T_END * 1000) + 1, 20):      # 20 ms frame grid
            ax.axvline(k, color=GRID, lw=1, zorder=0)
        ax.axhline(0, color=MUTED, lw=0.8, ls=":", zorder=1)
        ax.axhline(-10, color=MUTED, lw=1.2, ls="--", zorder=1)
        ax.fill_between(t * 1e3, p_db, -10, where=p_db < -10, color=color, alpha=0.18, lw=0)
        ax.plot(t * 1e3, p_db, color=color, lw=1.6, zorder=2)
        ax.text(0.01, 0.94, f"{v} km/h   $f_D$ = {fd:.1f} Hz   $T_c$ ≈ {tc*1e3:.0f} ms",
                transform=ax.transAxes, va="top", fontsize=11, color=INK,
                bbox=dict(boxstyle="round,pad=0.25", fc="white", ec="none", alpha=0.85))
        ax.text(T_END * 1e3 - 1, -11.2, "-10 dB", ha="right", va="top", fontsize=9, color=MUTED)
        ax.set_ylabel("|h(t)|² [dB]", color=INK)
        ax.set_ylim(-30, 10)
        ax.set_yticks([-30, -20, -10, 0, 10])
        ax.tick_params(colors=MUTED, labelcolor=INK)
        for s in ("top", "right"):
            ax.spines[s].set_visible(False)
        for s in ("left", "bottom"):
            ax.spines[s].set_color(MUTED)
    axes[-1].set_xlabel("time [ms]   (vertical grid = 20 ms frame)", color=INK)
    axes[-1].set_xlim(0, T_END * 1e3)
    axes[-1].set_xticks(range(0, int(T_END * 1e3) + 1, 20))
    fig.suptitle("Rayleigh fading power, 800 MHz, sum of 64 sinusoids (same realization)",
                 fontsize=12, color=INK, x=0.07, ha="left")
    fig.tight_layout()
    fig.savefig(out, dpi=150, facecolor="white")
    print(f"wrote {out}")


if __name__ == "__main__":
    main()
