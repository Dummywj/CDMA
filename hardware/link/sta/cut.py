"""Cut a netlist at every DFF and SRAM pin, leaving combinational logic for cec.

An optional third argument selects one NAND2 to replace by NOR2 as a negative control.
"""
import json, re, sys
src, dst = sys.argv[1:3]
flip = int(sys.argv[3]) if len(sys.argv) > 3 else 0
m = json.load(open(src))['modules']['rx_top']
ports = {}; cells = {}; clk = m['ports']['clk']['bits'][0]
def add(name, direction, bits): ports[name] = dict(direction=direction, bits=bits)
for n, p in m['ports'].items():
    if n != 'clk': add('p_' + n, p['direction'], p['bits'])
ffs = macros = 0
for n, c in m['cells'].items():
    t, k = c['type'], c['connections']; s = re.sub(r'\W', '_', n)
    if 'dfxtp' in t:
        ffs += 1; assert k['CLK'] == [clk], n
        add('q_' + s, 'input', k['Q']); add('d_' + s, 'output', k['D'])
    elif t.startswith('sram22_'):
        macros += 1; assert k['clk'] == [clk], n
        for pin, bits in k.items():
            if pin != 'clk': add(f'm_{s}_{pin}', 'input' if c['port_directions'][pin] == 'output' else 'output', bits)
    else: cells[n] = c
if flip:
    nands = sorted(n for n, c in cells.items() if c['type'].endswith('__nand2_1'))
    cells[nands[flip * 271 % len(nands)]]['type'] = 'sky130_fd_sc_hd__nor2_1'
ports = dict(sorted(ports.items()))
for c in cells.values(): c['attributes'] = {}
json.dump(dict(creator='cut', modules=dict(rx_top=dict(attributes={'top': '1'}, ports=ports, cells=cells, netnames={}))), open(dst, 'w'))
print(src, 'ffs', ffs, 'macros', macros, 'comb cells', len(cells), 'outputs', sum(len(p['bits']) for p in ports.values() if p['direction'] == 'output'))
