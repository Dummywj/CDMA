#!/usr/bin/env python3
"""Generate teaching SVGs for 4x upsampling and IS-95 transmit pulse shaping.

Outputs (same directory as this script):
  shaping-time.svg   time-domain stages: chips -> zero-stuffed -> shaped -> matched
  shaping-freq.svg   PSD of zero-stuffed / rectangular / FIR-shaped chip streams
  shaping-pulse.svg  FIR impulse response and Tx*Rx cascade with residual ISI

Coefficients: IS-2000-2-A Table 2.1.3.1.13.1-1 (Spreading Rate 1), h(k)=h(47-k).
Only numpy is required.
"""
import os
import sys
import numpy as np

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'scripts'))
from svg_inline_style import inline  # noqa: E402  (writes styles as attributes, no <style>)

OUT = os.path.dirname(os.path.abspath(__file__))
RC = 1.2288e6          # chip rate
OSR = 4                # samples per chip
FS = OSR * RC

H_HALF = [-0.025288315, -0.034167931, -0.035752323, -0.016733702, 0.021602514,
          0.064938487, 0.091002137, 0.081894974, 0.037071157, -0.021998074,
          -0.060716277, -0.051178658, 0.007874526, 0.084368728, 0.126869306,
          0.094528345, -0.012839661, -0.143477028, -0.211829088, -0.140513128,
          0.094601918, 0.441387140, 0.785875640, 1.0]
H = np.array(H_HALF + H_HALF[::-1])
D_TX = (len(H) - 1) / 2            # 23.5 samples

FONT = '"PingFang SC","Noto Sans CJK SC","Microsoft YaHei",-apple-system,sans-serif'
STYLE = f"""
<style>
  svg {{ --surface:#fcfcfb; --ink:#0b0b0b; --ink2:#52514e; --muted:#8a8984; --grid:#e6e5e1;
        --axis:#b9b8b2; --s1:#2a78d6; --s2:#eb6834; --s3:#1baf7a; --ghost:#c9c8c2; --band:#2a78d6; }}
  @media (prefers-color-scheme: dark) {{
    svg {{ --surface:#1a1a19; --ink:#f0efec; --ink2:#c3c2b7; --muted:#8d8c86; --grid:#2e2e2c;
          --axis:#55554f; --s1:#3987e5; --s2:#d95926; --s3:#199e70; --ghost:#4a4a46; --band:#3987e5; }}
  }}
  text {{ font-family:{FONT}; fill:var(--ink); }}
  .bg {{ fill:var(--surface); }}
  .t1 {{ font-size:22px; font-weight:700; }}
  .t2 {{ font-size:14px; fill:var(--ink2); }}
  .pt {{ font-size:16px; font-weight:700; }}
  .ps {{ font-size:13px; fill:var(--ink2); }}
  .tick {{ font-size:12px; fill:var(--muted); }}
  .lab {{ font-size:12.5px; fill:var(--ink2); }}
  .note {{ font-size:12.5px; fill:var(--ink); }}
  .grid {{ stroke:var(--grid); stroke-width:1; }}
  .axis {{ stroke:var(--axis); stroke-width:1; }}
  .s1 {{ stroke:var(--s1); fill:none; stroke-width:2; stroke-linejoin:round; }}
  .s2 {{ stroke:var(--s2); fill:none; stroke-width:2; stroke-linejoin:round; }}
  .s3 {{ stroke:var(--s3); fill:none; stroke-width:2; stroke-linejoin:round; }}
  .ghost {{ stroke:var(--ghost); fill:none; stroke-width:1.2; }}
  .dash {{ stroke-dasharray:5 4; }}
  .mask {{ stroke:var(--ink2); fill:none; stroke-width:1.2; stroke-dasharray:3 3; }}
  .f1 {{ fill:var(--s1); stroke:var(--surface); stroke-width:2; }}
  .f2 {{ fill:var(--s2); stroke:var(--surface); stroke-width:2; }}
  .f3 {{ fill:var(--s3); stroke:var(--surface); stroke-width:2; }}
  .hollow {{ fill:var(--surface); stroke:var(--muted); stroke-width:1.5; }}
  .band {{ fill:var(--band); opacity:.07; }}
</style>"""


def esc(s):
    return s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")


class Panel:
    """A single plot area with linear axes."""

    def __init__(self, x, y, w, h, xr, yr):
        self.x, self.y, self.w, self.h = x, y, w, h
        self.xr, self.yr = xr, yr
        self.parts = []

    def X(self, v):
        return self.x + (np.asarray(v, float) - self.xr[0]) / (self.xr[1] - self.xr[0]) * self.w

    def Y(self, v):
        v = np.clip(np.asarray(v, float), self.yr[0], self.yr[1])
        return self.y + self.h - (v - self.yr[0]) / (self.yr[1] - self.yr[0]) * self.h

    def frame(self, xticks, yticks, xfmt=str, yfmt=str, xlabel="", ylabel="", zero=False):
        p = self.parts
        for t in yticks:
            yy = self.Y(t)
            p.append(f'<line class="grid" x1="{self.x}" x2="{self.x + self.w}" y1="{yy:.1f}" y2="{yy:.1f}"/>')
            p.append(f'<text class="tick" x="{self.x - 8}" y="{yy + 4:.1f}" text-anchor="end">{yfmt(t)}</text>')
        for t in xticks:
            xx = self.X(t)
            p.append(f'<text class="tick" x="{xx:.1f}" y="{self.y + self.h + 18}" text-anchor="middle">{xfmt(t)}</text>')
        base = self.Y(0) if zero else self.y + self.h
        p.append(f'<line class="axis" x1="{self.x}" x2="{self.x + self.w}" y1="{base:.1f}" y2="{base:.1f}"/>')
        if xlabel:
            p.append(f'<text class="lab" x="{self.x + self.w}" y="{self.y + self.h + 36}" text-anchor="end">{esc(xlabel)}</text>')
        if ylabel:
            p.append(f'<text class="lab" x="{self.x - 8}" y="{self.y - 10}" text-anchor="start" transform="translate(-30,0)">{esc(ylabel)}</text>')

    def line(self, xs, ys, cls):
        xs, ys = np.asarray(xs, float), np.asarray(ys, float)
        keep = (xs >= self.xr[0]) & (xs <= self.xr[1])
        xs, ys = xs[keep], ys[keep]
        pts = " ".join(f"{a:.1f},{b:.1f}" for a, b in zip(self.X(xs), self.Y(ys)))
        self.parts.append(f'<polyline class="{cls}" points="{pts}"/>')

    def stems(self, xs, ys, dotcls, stemcls, r=4.5, tips=None, zero_hollow=False):
        y0 = self.Y(0)
        for i, (a, b) in enumerate(zip(xs, ys)):
            xx, yy = float(self.X(a)), float(self.Y(b))
            tip = f"<title>{esc(tips[i])}</title>" if tips else ""
            if zero_hollow and abs(b) < 1e-12:
                self.parts.append(f'<circle class="hollow" cx="{xx:.1f}" cy="{yy:.1f}" r="3">{tip}</circle>')
                continue
            self.parts.append(f'<line class="{stemcls}" x1="{xx:.1f}" x2="{xx:.1f}" y1="{y0:.1f}" y2="{yy:.1f}" stroke-width="1.6"/>')
            self.parts.append(f'<circle class="{dotcls}" cx="{xx:.1f}" cy="{yy:.1f}" r="{r}">{tip}</circle>')

    def vline(self, v, cls="mask", label=None, anchor="start", dy=14):
        xx = float(self.X(v))
        self.parts.append(f'<line class="{cls}" x1="{xx:.1f}" x2="{xx:.1f}" y1="{self.y}" y2="{self.y + self.h}"/>')
        if label:
            off = 4 if anchor == "start" else -4
            self.parts.append(f'<text class="tick" x="{xx + off:.1f}" y="{self.y + dy}" text-anchor="{anchor}">{esc(label)}</text>')

    def hline(self, v, cls="mask", label=None):
        yy = float(self.Y(v))
        self.parts.append(f'<line class="{cls}" x1="{self.x}" x2="{self.x + self.w}" y1="{yy:.1f}" y2="{yy:.1f}"/>')
        if label:
            self.parts.append(f'<text class="tick" x="{self.x + self.w - 4}" y="{yy - 5:.1f}" text-anchor="end">{esc(label)}</text>')

    def text(self, x, y, s, cls="note", anchor="start"):
        self.parts.append(f'<text class="{cls}" x="{x:.1f}" y="{y:.1f}" text-anchor="{anchor}">{esc(s)}</text>')

    def svg(self):
        return "\n".join(self.parts)


def title_block(t, sub, x=40):
    return (f'<text class="t1" x="{x}" y="40">{esc(t)}</text>'
            f'<text class="t2" x="{x}" y="64">{esc(sub)}</text>')


def panel_title(x, y, t, sub):
    return (f'<text class="pt" x="{x}" y="{y}">{esc(t)}</text>'
            f'<text class="ps" x="{x}" y="{y + 19}">{esc(sub)}</text>')


def legend(x, y, items):
    out, cx = [], x
    for cls, kind, label in items:
        if kind == "line":
            out.append(f'<line class="{cls}" x1="{cx}" x2="{cx + 22}" y1="{y - 4}" y2="{y - 4}"/>')
        else:
            out.append(f'<circle class="{cls}" cx="{cx + 11}" cy="{y - 4}" r="4.5"/>')
        out.append(f'<text class="lab" x="{cx + 28}" y="{y}">{esc(label)}</text>')
        cx += 40 + 13 * len(label)
    return "\n".join(out)


def write(name, w, h, aria, body):
    svg = (f'<svg xmlns="http://www.w3.org/2000/svg" width="{w}" height="{h}" viewBox="0 0 {w} {h}" '
           f'role="img" aria-label="{esc(aria)}">{STYLE}\n<rect class="bg" width="{w}" height="{h}"/>\n{body}\n</svg>\n')
    with open(os.path.join(OUT, name), "w", encoding="utf-8") as f:
        f.write(inline(svg))
    print("wrote", name)


# ---------------------------------------------------------------- time domain
def fig_time():
    chips = np.array([1, -1, 1, 1, -1, -1, -1, 1, -1, 1, 1, -1, 1, -1, -1, 1], float)
    K = len(chips)
    u = np.zeros(K * OSR)
    u[::OSR] = chips
    s = np.convolve(u, H)                       # Tx shaped, delay 23.5 samples
    q = np.convolve(H, H)
    r = np.convolve(s, H) / q.max()             # after matched filter, delay 47
    W, PW, PH, X0 = 1180, 1040, 150, 100
    xr = (-0.6, K - 0.1)
    xt = list(range(0, K))
    body = [title_block("4 倍上采样与发端成形：时域四个阶段",
                        "同一串 16 个码片（实数示意，I、Q 两路各自独立做相同处理）；横轴单位为 chip，Tc ≈ 0.814 μs，Ts = Tc/4 ≈ 0.203 μs")]
    ys = [100, 310, 520, 790]
    # A: chip-rate samples + NRZ view
    pa = Panel(X0, ys[0] + 40, PW, PH - 30, xr, (-1.5, 1.5))
    pa.frame(xt, [-1, 0, 1], zero=True, xlabel="时间 / chip")
    nx = np.repeat(np.arange(K + 1) - 0.5, 2)[1:-1]
    pa.line(nx, np.repeat(chips, 2), "ghost dash")
    pa.stems(np.arange(K), chips, "f1", "s1", tips=[f"chip {k}: {int(c):+d}" for k, c in enumerate(chips)])
    body += [panel_title(X0, ys[0] + 4, "① IS-95 扩频后：每 chip 一个样本（1.2288 Msps）",
                         "当前模型就在这一层工作；虚线是“直接当方波发出去”的样子——边沿陡峭，频谱很宽"), pa.svg()]
    # B: zero-stuffed
    pb = Panel(X0, ys[1] + 40, PW, PH - 30, xr, (-1.5, 1.5))
    pb.frame(xt, [-1, 0, 1], zero=True, xlabel="时间 / chip")
    n = np.arange(K * OSR)
    pb.stems(n / OSR, u, "f1", "s1", r=4, zero_hollow=True,
             tips=[f"n={i}: {u[i]:+.0f}" + ("（插入的零）" if i % OSR else "") for i in n])
    body += [panel_title(X0, ys[1] + 4, "② 4 倍上采样：每两个码片之间插 3 个零（4.9152 Msps）",
                         "u[n] = Σ a[k]·δ[n−4k]；空心点是占位零。只是把时间网格变细，信息量与码片率都不变"), pb.svg()]
    # C: shaped
    pc = Panel(X0, ys[2] + 40, PW, PH + 10, xr, (-2.6, 2.6))
    pc.frame(xt, [-2, -1, 0, 1, 2], zero=True, xlabel="时间 / chip（已扣除 23.5 样本群时延）")
    tt = (np.arange(len(H)) - D_TX) / OSR
    for k, c in enumerate(chips):
        pc.line(k + tt, c * H, "ghost")
    ts = (np.arange(len(s)) - D_TX) / OSR
    m = (ts >= xr[0]) & (ts <= xr[1])
    pc.line(ts[m], s[m], "s1")
    pc.parts.append(legend(X0 + PW - 430, ys[2] + 22,
                           [("ghost", "line", "单个码片产生的脉冲 a[k]·p[n−4k]"), ("s1", "line", "叠加后的 s[n]")]))
    body += [panel_title(X0, ys[2] + 4, "③ 48 抽头成形 FIR：每个码片变成一段约 12 chip 长的平滑脉冲，相邻脉冲互相重叠",
                         "s[n] = Σ a[k]·p[n−4k]；波形连续平滑，峰值不再严格等于 ±1——这是用时域展宽换取窄带频谱"), pc.svg()]
    # D: after matched filter, sampled at chip centres
    pd = Panel(X0, ys[3] + 40, PW, PH - 20, xr, (-1.5, 1.5))
    pd.frame(xt, [-1, 0, 1], zero=True, xlabel="时间 / chip（已扣除收发合计 47 样本群时延）")
    tr = (np.arange(len(r)) - 2 * D_TX) / OSR
    m = (tr >= xr[0]) & (tr <= xr[1])
    pd.line(tr[m], r[m], "s3")
    samp = r[47::OSR][:K]
    pd.stems(np.arange(K), samp, "f2", "s2", r=4.5,
             tips=[f"chip {k}: 发 {int(chips[k]):+d}，抽样 {v:+.3f}" for k, v in enumerate(samp)])
    err = np.abs(samp - chips).max()
    pd.parts.append(legend(X0 + PW - 360, ys[3] + 22,
                           [("s3", "line", "匹配滤波输出"), ("f2", "dot", "每 chip 抽 1 个样本")]))
    body += [panel_title(X0, ys[3] + 4, "④ 接收匹配 FIR 后每 4 点取 1 点：回到 chip 速率，符号与原码片一致",
                         f"无噪声单径下抽样值偏离 ±1 最多 {err:.3f}——这是 IS-95 FIR 本身的残余码间干扰（不是严格奈奎斯特脉冲）"), pd.svg()]
    write("shaping-time.svg", W, 1010, "4 倍上采样与发端成形 FIR 的时域四个阶段", "\n".join(body))


# ------------------------------------------------------------ frequency domain
def psd_db(pulse, f):
    """PSD of i.i.d. +-1 chips through pulse (samples at FS), normalised to its DC value."""
    n = np.arange(len(pulse))
    P = np.abs(np.exp(-2j * np.pi * np.outer(f, n) / FS) @ pulse) ** 2
    return 10 * np.log10(P / P[np.argmin(np.abs(f))] + 1e-30)


def fig_freq():
    f = np.linspace(-FS / 2, FS / 2, 2401)
    zs = np.zeros_like(f)                       # zero-stuffed impulses: flat
    rect = psd_db(np.ones(OSR), f)
    fir = psd_db(H, f)
    W, H_ = 1180, 640
    body = [title_block("4 倍上采样与发端成形：频域对比（随机 ±1 码片的功率谱，DC 归一化）",
                        "采样率 4.9152 MHz，可表示频率 ±2.4576 MHz；码片率 1.2288 MHz 对应的“原基带”只有 ±614.4 kHz")]
    fk = f / 1e3
    # left: full span
    pl = Panel(90, 150, 600, 380, (-2457.6, 2457.6), (-70, 5))
    pl.parts.append(f'<rect class="band" x="{pl.X(-614.4):.1f}" y="{pl.y}" width="{pl.X(614.4) - pl.X(-614.4):.1f}" height="{pl.h}"/>')
    pl.frame([-2457.6, -1228.8, -614.4, 0, 614.4, 1228.8, 2457.6], [-60, -40, -20, 0],
             xfmt=lambda v: f"{v:g}", yfmt=lambda v: f"{v:g}", xlabel="频率 / kHz", ylabel="dB")
    pl.line(fk, zs, "s2 dash")
    pl.line(fk, rect, "s3")
    pl.line(fk, fir, "s1")
    pl.hline(-40, label="−40 dB")
    for v in (-1228.8, 1228.8):
        pl.vline(v, cls="grid")
    pl.text(pl.X(0), pl.y + 18, "原基带 ±614.4 kHz", "tick", "middle")
    pl.text(pl.X(-1843), pl.Y(0) + 18, "镜像", "tick", "middle")
    pl.text(pl.X(1843), pl.Y(0) + 18, "镜像", "tick", "middle")
    body += [panel_title(90, 108, "全带宽视图", "插零后的冲激串在 ±2.4576 MHz 内处处平坦——基带谱被周期复制成镜像"), pl.svg()]
    # right: zoom 0..1.5 MHz
    pr = Panel(780, 150, 360, 380, (0, 1500), (-70, 5))
    pr.frame([0, 590, 740, 1228.8], [-60, -40, -20, 0], xfmt=lambda v: f"{v:g}", yfmt=lambda v: f"{v:g}",
             xlabel="频率 / kHz")
    # spec mask: passband ±1.5 dB to 590k, stopband <=-40 dB from 740k
    pb_db = fir[(f >= 0) & (f <= 590e3)]
    mid = (pb_db.max() + pb_db.min()) / 2       # ripple is specified about the passband centre
    pr.parts.append(f'<polyline class="mask" points="{pr.X(0):.1f},{pr.Y(mid + 1.5):.1f} {pr.X(590):.1f},{pr.Y(mid + 1.5):.1f}"/>')
    pr.parts.append(f'<polyline class="mask" points="{pr.X(0):.1f},{pr.Y(mid - 1.5):.1f} {pr.X(590):.1f},{pr.Y(mid - 1.5):.1f} {pr.X(590):.1f},{pr.Y(-70):.1f}"/>')
    pr.parts.append(f'<polyline class="mask" points="{pr.X(740):.1f},{pr.Y(5):.1f} {pr.X(740):.1f},{pr.Y(-40):.1f} {pr.X(1500):.1f},{pr.Y(-40):.1f}"/>')
    m = f >= 0
    pr.line(fk[m], zs[m], "s2 dash")
    pr.line(fk[m], rect[m], "s3")
    pr.line(fk[m], fir[m], "s1")
    pr.text(pr.X(600), pr.Y(-30), "通带 590 kHz", "tick", "end")
    pr.text(pr.X(750), pr.Y(-46), "阻带 ≥740 kHz", "tick")
    body += [panel_title(780, 108, "0–1.5 MHz 放大与规范模板", "虚线框：IS-2000-2-A SR1 基带滤波要求"), pr.svg()]
    body.append(legend(90, 590, [("s2 dash", "line", "② 仅插零（未滤波）"),
                                 ("s3", "line", "直接方波（每 chip 保持 4 点）"),
                                 ("s1", "line", "③ 48 抽头成形 FIR")]))
    body.append('<text class="note" x="90" y="618">功率落在 740 kHz 以外的比例：方波约 14.5%（740 kHz 处仅 −6 dB，第一旁瓣 −13 dB）；成形 FIR 约 0.004%（阻带 ≤ −46 dB）。</text>')
    body.append('<text class="note" x="90" y="640">代价：通带内有约 1.9 dB 峰峰值起伏（在规范 ±1.5 dB 内），且脉冲在时域被拉长到约 12 chip。</text>')
    write("shaping-freq.svg", W, 665, "4 倍上采样与发端成形 FIR 的频域对比", "\n".join(body))


# ------------------------------------------------------------- pulse and ISI
def fig_pulse():
    q = np.convolve(H, H)
    q = q / q.max()
    W = 1180
    body = [title_block("成形脉冲本身：单个码片的冲激响应与收发级联",
                        "左：发端 FIR p[n]（48 点，间隔 Tc/4）；右：p 与匹配滤波 p[47−n] 级联后的 q[n]，橙点为整 chip 抽样时刻")]
    pl = Panel(90, 150, 470, 330, (-6.2, 6.2), (-0.35, 1.15))
    pl.frame(list(range(-6, 7, 2)), [0, 0.5, 1], yfmt=lambda v: f"{v:g}", xlabel="相对时间 / chip", zero=True)
    t = (np.arange(len(H)) - D_TX) / OSR
    pl.line([-6.2, -0.5, -0.5, 0.5, 0.5, 6.2], [0, 0, 1, 1, 0, 0], "s3 dash")
    pl.stems(t, H, "f1", "s1", r=3.5, tips=[f"h({k}) = {v:+.9f}" for k, v in enumerate(H)])
    body += [panel_title(90, 108, "发端 FIR 冲激响应", "蓝：p[n]，持续 ±6 chip；绿色虚线：方波脉冲，只占 1 chip"), pl.svg()]
    pr = Panel(670, 150, 470, 330, (-12, 12), (-0.35, 1.15))
    pr.frame(list(range(-12, 13, 4)), [0, 0.5, 1], yfmt=lambda v: f"{v:g}", xlabel="相对时间 / chip", zero=True)
    tq = (np.arange(len(q)) - 47) / OSR
    pr.line(tq, q, "s1")
    kc = np.arange(-11, 12)
    vc = q[47 + OSR * kc]
    pr.stems(kc, vc, "f2", "s2", r=4, tips=[f"{k:+d} chip: {v:+.4f}" for k, v in zip(kc, vc)])
    isi_db = 10 * np.log10((vc ** 2).sum() - 1)
    worst = np.abs(vc[kc != 0]).max()
    pr.text(pr.X(1.2), pr.Y(1.0) + 4, "主峰 = 1（本码片）")
    pr.text(pr.X(4.3), pr.Y(0.22), f"±4 chip 处残余 {worst:.3f}")
    body += [panel_title(670, 108, "收发级联 q = p * p", f"非零整 chip 处的值就是码间干扰：最大 {worst:.3f}，总 ISI 功率 {isi_db:.1f} dB"), pr.svg()]
    body.append(legend(90, 545, [("s1", "line", "成形 / 级联脉冲"), ("s3 dash", "line", "方波脉冲"), ("f2", "dot", "整 chip 抽样点")]))
    body.append('<text class="note" x="90" y="573">IS-95 FIR 不是严格的根升余弦，级联后不满足零 ISI；但残余 ISI 远低于 CDMA 自身的多址干扰与扩频处理增益，可以接受。</text>')
    write("shaping-pulse.svg", W, 600, "IS-95 成形 FIR 冲激响应与收发级联的残余码间干扰", "\n".join(body))


if __name__ == "__main__":
    fig_time()
    fig_freq()
    fig_pulse()
