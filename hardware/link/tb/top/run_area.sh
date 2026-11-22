#!/usr/bin/env bash
set -euo pipefail

root=$(cd "$(dirname "$0")/../../../.." && pwd)
out=${1:-"$root/results/link-rtl/top/area"}
rtl="$root/hardware/link/rtl"
lib=${SKY130_LIBERTY:-/usr/local/share/yosys/liberty/sky130_fd_sc_hd/sky130_fd_sc_hd__tt_025C_1v80.lib}
mkdir -p "$out"
out=$(cd "$out" && pwd)
cd "$out"

python3 "$root/hardware/link/scripts/gen_width_pkg.py" "$root/hardware/link/widths/wide_f1.json" -o link_width_pkg.svh
{
    for source in fx_primitives rx_pn_gen rx_agc rx_mf rx_delay_buf rx_searcher rx_fingers rx_pilot_ma rx_mrc_deint rx_viterbi rx_top; do
        printf 'read_verilog -sv -I. "%s/%s.sv"\n' "$rtl" "$source"
    done
    printf 'hierarchy -check -top rx_top\nsynth -top rx_top\n'
    printf 'dfflibmap -liberty "%s"\nabc -fast -liberty "%s"\nopt_clean\n' "$lib" "$lib"
    printf 'tee -o stat.json stat -json -liberty "%s"\nstat -liberty "%s"\n' "$lib" "$lib"
} > synth.ys
yosys -Q -T -s synth.ys > yosys.log 2>&1

# Count each instance, including its arithmetic submodules. The top's
# exclusive contribution is the mapped controller and interface logic.
python3 - <<'PY'
import json
import math
from pathlib import Path

report = json.loads(Path('stat.json').read_text())
stats = {name.removeprefix('\\'): values for name, values in report['modules'].items()}

def area(name):
    module = stats[name]
    return module.get('area', 0) + sum(
        count * area(child) for child, count in module['num_cells_by_type'].items() if child in stats)

lines = ['module,area_um2']
for child in sorted(stats['rx_top']['num_cells_by_type']):
    if child in stats:
        name = child.split('\\')[1] if child.startswith('$paramod') else child
        lines.append(f'{name},{area(child):.4f}')
total = area('rx_top')
assert math.isclose(total, report['design']['area'], abs_tol=0.01), 'Mapped area sums differ'
lines.append(f'rx_top_control,{stats["rx_top"]["area"]:.4f}')
lines.append(f'rx_top_total,{total:.4f}')
Path('summary.csv').write_text('\n'.join(lines) + '\n')
print('\n'.join(lines))
PY
