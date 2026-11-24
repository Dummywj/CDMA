#!/usr/bin/env bash
# Yosys area run for an arbitrary width table, optionally with SRAM22 macros.
# Usage: area_run.sh <widths.json> <out_dir> [sram22: 0|1]
# SRAM22 macros are blackboxes: they contribute 0 std-cell area and are
# counted separately (macros.csv) by instance count.
set -euo pipefail
root=$(git -C "$(dirname "$0")" rev-parse --show-toplevel)
widths=$(realpath "$1")
out=$2
sram=${3:-0}
rtl="$root/hardware/link/rtl"
lib=${SKY130_LIBERTY:-/usr/local/share/yosys/liberty/sky130_fd_sc_hd/sky130_fd_sc_hd__tt_025C_1v80.lib}
mkdir -p "$out"; out=$(cd "$out" && pwd); cd "$out"
defs=""; [ "$sram" = 1 ] && defs="-DLINK_SRAM22"
python3 "$root/hardware/link/scripts/gen_width_pkg.py" "$widths" -o link_width_pkg.svh
{
    for s in fx_primitives rx_pn_gen rx_agc rx_mf rx_delay_buf rx_searcher rx_fingers rx_pilot_ma rx_mrc_deint rx_viterbi rx_top; do
        printf 'read_verilog -sv %s -I. -I"%s" "%s/%s.sv"\n' "$defs" "$rtl" "$rtl" "$s"
    done
    printf 'hierarchy -check -top rx_top\nsynth -top rx_top\n'
    printf 'dfflibmap -liberty "%s"\nabc -fast -liberty "%s"\nopt_clean\n' "$lib" "$lib"
    printf 'tee -o stat.json stat -json -liberty "%s"\n' "$lib"
} > synth.ys
yosys -Q -T -s synth.ys > yosys.log 2>&1
python3 - <<'PY'
import json
from pathlib import Path
rep = json.loads(Path('stat.json').read_text())
st = {n.removeprefix('\\'): v for n, v in rep['modules'].items()}
def area(n):
    m = st[n]
    return m.get('area', 0) + sum(c * area(ch) for ch, c in m['num_cells_by_type'].items() if ch in st)
def macros(n):
    m = st[n]; t = 0
    for ch, c in m['num_cells_by_type'].items():
        if 'sram22' in ch: t += c
        elif ch in st: t += c * macros(ch)
    return t
lines = ['module,area_um2,sram22_macros']
for ch in sorted(st['rx_top']['num_cells_by_type']):
    if ch in st and 'sram22' not in ch:
        nm = ch.split('\\')[1] if ch.startswith('$paramod') else ch
        lines.append(f'{nm},{area(ch):.4f},{macros(ch)}')
lines.append(f'rx_top_control,{st["rx_top"]["area"]:.4f},0')
lines.append(f'rx_top_total,{area("rx_top"):.4f},{macros("rx_top")}')
Path('summary.csv').write_text('\n'.join(lines) + '\n')
Path('macros.csv').write_text(f'sram22_macros,{macros("rx_top")}\n')
print('\n'.join(lines))
PY
