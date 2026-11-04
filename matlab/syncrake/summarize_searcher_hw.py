#!/usr/bin/env python3
"""Summarize matched Searcher experiments and render standalone SVG figures."""
import csv
import math
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
DEST = ROOT / 'results/searcher-hw'


def read(path):
    with path.open() as f:
        return [{k: float(v) for k, v in r.items()} for r in csv.DictReader(f)]


def table(headers, rows):
    return '\n'.join(['| ' + ' | '.join(headers) + ' |',
                      '| ' + ' | '.join(['---'] * len(headers)) + ' |'] +
                     ['| ' + ' | '.join(map(str, row)) + ' |' for row in rows])


def threshold(rows):
    for a, b in zip(rows, rows[1:]):
        if a['BER'] >= 1e-3 >= b['BER'] > 0:
            return a['EbNo_dB'] + (b['EbNo_dB'] - a['EbNo_dB']) * (
                -3 - math.log10(a['BER'])) / (math.log10(b['BER']) - math.log10(a['BER']))
    raise ValueError('No positive BER crossing at 1e-3')


def figure(series):
    colors = ['#2563eb', '#f97316', '#16a34a', '#dc2626']
    svg = ['<svg xmlns="http://www.w3.org/2000/svg" width="1000" height="580" viewBox="0 0 1000 580">',
           '<rect width="1000" height="580" fill="white"/>',
           '<g font-family="sans-serif" font-size="16" fill="#222">',
           '<text x="70" y="30">导频分段能量 Searcher 与原同步相关 Searcher</text>']
    def x(v): return 80 + (v + 4) * 77
    def y(v): return 60 + (-math.log10(max(v, 1e-6))) * 73
    for e in range(7):
        yy = y(10**-e)
        svg += [f'<path d="M80 {yy} H850" stroke="#ddd"/>',
                f'<text x="20" y="{yy+5}">10^-{e}</text>']
    for eb in range(-4, 7):
        xx = x(eb)
        svg += [f'<path d="M{xx} 60 V498" stroke="#eee"/>',
                f'<text x="{xx-8}" y="525">{eb}</text>']
    for i, (name, rows) in enumerate(series.items()):
        points = ' '.join(f'{x(r["EbNo_dB"]):.2f},{y(r["BER"]):.2f}' for r in rows if r['BER'] > 0)
        svg += [f'<polyline points="{points}" fill="none" stroke="{colors[i]}" stroke-width="2"/>',
                f'<text x="865" y="{90+i*30}" fill="{colors[i]}">{name}</text>']
    svg += ['<text x="400" y="560">Eb/N0（dB）</text>',
            '<text x="865" y="250">每点 1000 批</text>',
            '<text x="865" y="280">零误码点省略</text>', '</g></svg>']
    result = '\n'.join(svg)
    (DEST / 'ber-comparison.svg').write_text(result)
    (ROOT / 'docs/pic/searcher-hw-ber.svg').write_text(result)


def main():
    series, timing = {}, {}
    for name in ['C', 'C-hw', 'D', 'D-hw']:
        folder = DEST / name if name.endswith('-hw') else ROOT / 'results/syncrake-shaping' / name
        series[name] = read(folder / 'ber.csv')
        timing[name] = read(folder / 'timing.csv')
        assert len(series[name]) == len(timing[name]) == 41
        assert all(r['EbNo_dB'] == -4 + .25*i and r['Bits'] == 768000 and r['Batches'] == 1000
                   for i, r in enumerate(series[name]))
    figure(series)
    report = ['## 实测参数表与 BER 对比',
              '以下统计由 CSV 自动生成；完整参数表包含全部 100 种设置与五个信噪比。',
              '### 2 dB 下相干长度与观测长度的取舍（T=2）']
    param_rows = []
    for c in ['C', 'D']:
        for r in read(DEST / f'study-{c}.csv'):
            if r['EbNo_dB'] == 2 and r['T'] == 2 and (r['Nc']*r['M'] == 98304 or r['Nc'] == 2048):
                param_rows.append([c, int(r['Nc']), int(r['M']), int(r['Nc']*r['M']),
                                   f'{r["LockRate"]:.3f}', f'{r["ExactRate"]:.3f}',
                                   f'{r["WithinQuarterRate"]:.3f}', f'{r["MAE_chips"]:.4f}',
                                   f'{r["FallbackRate"]:.3f}'])
    report += [table(['信道', 'Nc', 'M', '总 chip', '锁定率', '精确率', '±1/4 chip', 'MAE/chip', '回退率'], param_rows),
               '### 推荐设置的五点研究结果（每点 200 批）']
    threshold_rows = []
    for c in ['C', 'D']:
        for r in read(DEST / f'study-{c}.csv'):
            if r['EbNo_dB'] == 2 and r['Nc'] == 2048 and r['M'] == 48:
                threshold_rows.append([c, int(r['T']), f'{r["LockRate"]:.3f}', f'{r["WithinQuarterRate"]:.3f}', f'{r["FallbackRate"]:.3f}'])
    report += [table(['信道', 'T', '锁定率（2 dB）', '±1/4 chip', '回退率'], threshold_rows)]
    chosen = []
    for c in ['C', 'D']:
        for r in read(DEST / f'study-{c}.csv'):
            if (r['Nc'], r['M'], r['T']) == (2048, 48, 2):
                chosen.append([c, f'{r["EbNo_dB"]:g}', *[f'{r[k]:.4f}' for k in
                    ['LockRate', 'FalseLockRate', 'ExactRate', 'WithinQuarterRate', 'MAE_chips', 'FallbackRate']]])
    report += [table(['信道', 'Eb/N0/dB', '锁定率', '误锁率', '精确率', '±1/4 chip', 'MAE/chip', '回退率'], chosen),
               '200 批中未观察到误锁不等于概率为零；零事件时单侧 95% 二项上界约为 1.49%。',
               '### 完整 BER 扫描', '![BER 对比](../pic/searcher-hw-ber.svg)']
    thresholds = {k: threshold(v) for k, v in series.items()}
    report += [table(['组别', 'BER=1e-3 的 Eb/N0/dB', '相对原算法/dB'],
                     [[k, f'{v:.4f}', '—' if not k.endswith('-hw') else f'{v-thresholds[k[0]]:+.4f}']
                      for k, v in thresholds.items()]),
               '门限用相邻两点的 log10(BER) 线性插值。差值为同信道 hw 减 legacy；正值表示损失，负值表示改善。它是 Monte Carlo 点估计，不代表四位小数的统计精度。']
    report += [table(['Eb/N0/dB'] + list(series),
                     [[f'{-4+.25*i:g}'] + [f'{rows[i]["BER"]:.7g}' for rows in series.values()]
                      for i in range(41)]), '### 定时与锁定（每点 1000 批）']
    rows = []
    for name in series:
        for b, t in zip(series[name], timing[name]):
            if b['EbNo_dB'] in [-4, -2, 0, 2, 4, 6]:
                rows.append([name, f'{b["EbNo_dB"]:g}', f'{b["SyncLockRate"]:.3f}',
                             f'{t["ExactDelayRate"]:.3f}', f'{t["WithinQuarterChipRate"]:.3f}',
                             f'{t["DelayMAE_chips"]:.5f}'])
    report += [table(['组别', 'Eb/N0/dB', '锁定率', '双径精确率', '双径±1/4 chip', 'MAE/chip'], rows)]
    report += ['### 结果解释与限制',
               f'BER=1e-3 处，C-hw 相对 C 的门限变化为 {thresholds["C-hw"]-thresholds["C"]:+.3f} dB，'
               f'D-hw 相对 D 为 {thresholds["D-hw"]-thresholds["D"]:+.3f} dB。'
               '这同时包含导频参考从幅度 0.25 的同步信道改为幅度 0.5 的导频、有限相干窗、能量累加和门限变化，不能把差异全归因于非相干积累。',
               '更高锁定率仅说明强径被检测，不能代替弱径恢复指标。C 的相邻样本峰偏移仍存在；'
               '当前算法没有强径抵消或联合多径拟合。参数选择只覆盖给定的静态两径、四相位网格及候选集合，未证明全局最优。',
               '完整 41 点 timing.csv 同时包含批次 BER 标准误和近似 95% 区间；低误码区域样本有限，零误码不能证明没有误码平台。',
               '### 验证输出', '```text',
               (DEST / 'verification.log').read_text().strip(),
               (DEST / 'archive-verification.log').read_text().strip(), '```']
    paired = []
    with (DEST / 'paired.csv').open() as f:
        for r in csv.DictReader(f):
            if float(r['EbNo_dB']) in [0, 1, 2, 3]:
                paired.append([r['Case'], r['EbNo_dB'], *[f'{float(r[k]):.7g}' for k in
                    ['PairedBERDelta', 'CI95Lower', 'CI95Upper']]])
    report += ['### 配对差异与归档审计',
               table(['信道', 'Eb/N0/dB', 'hw−legacy BER', '批次配对95%下限', '批次配对95%上限'], paired),
               '置信区间以1000个独立批次的误码率差计算标准误，保留批内相关性；它描述固定信噪比的BER差，不是插值门限的置信区间。',
               '完整扫描在两个并行 MATLAB 进程执行，均以退出码0结束；C/D函数含绘图耗时分别4275.31/3561.86秒，约71.26/59.36分钟。归档中的累计时间在最终绘图前记录，因此略短。',
               '```text', (DEST / 'audit.log').read_text().strip(),
               (DEST / 'additional-codecheck.log').read_text().strip(), '```']
    text = '\n\n'.join(report)
    doc = ROOT / 'docs/design/searcher-hw.md'
    prefix = doc.read_text().split('<!-- GENERATED RESULTS -->')[0]
    doc.write_text(prefix + '<!-- GENERATED RESULTS -->\n\n' + text + '\n')
    (DEST / 'summary.md').write_text(text + '\n')
    with (DEST / 'thresholds.csv').open('w') as f:
        writer = csv.writer(f); writer.writerow(['Case', 'EbNoAtBER1e3_dB', 'DeltaVsLegacy_dB'])
        for k, v in thresholds.items(): writer.writerow([k, v, v-thresholds[k[0]]])
    print(table(['Case', 'EbNo at 1e-3', 'delta'], [[k, f'{v:.4f}', f'{v-thresholds[k[0]]:+.4f}'] for k, v in thresholds.items()]))


if __name__ == '__main__':
    main()
