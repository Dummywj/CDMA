"""Add balanced fanout trees and isolate SRAM and external loads after ABC."""

from collections import defaultdict
import json
import re


def input_caps(library):
    # Use the larger SS pin capacitance of the two edges, in fF.
    caps = {}
    for name, body in re.findall(r'^    cell \("([^"]+)"\) \{(.*?)^    }',
                                 library.read_text(), re.M | re.S):
        for pin, data in re.findall(r'^        pin \("([^"]+)"\) \{(.*?)^        }', body, re.M | re.S):
            values = re.findall(r'(?:rise|fall)_capacitance : ([\d.]+)', data)
            if values:
                caps[name, pin] = 1000 * max(map(float, values))
    return caps


def buffer_netlist(directory, limit, drive, wire_ff):
    design = json.loads((directory / 'raw.json').read_text())
    top = design['modules']['rx_top']
    cells = top['cells']
    nets = top['netnames']
    clk = top['ports']['clk']['bits'][0]
    next_bit = max(b for net in nets.values() for b in net['bits'] if isinstance(b, int)) + 1
    loads = defaultdict(list)
    caps = input_caps(directory / 'logic.lib')

    def strength(branch):
        # Leave margin to the SS buf_1 maximum (81.492 fF).
        load = sum(wire_ff + cap for _, _, cap in branch)
        return max(drive, 2 if load > 55 else 1)

    def buffer(source, strength):
        nonlocal next_bit
        bit = next_bit
        next_bit += 1
        name = f'rx_buf_{bit}'
        nets[name + '_x'] = dict(bits=[bit], hide_name=0, attributes={})
        pins = dict(A=[source], X=[bit])
        cells[name] = dict(type=f'sky130_fd_sc_hd__buf_{strength}', hide_name=0,
                           connections=pins, parameters={}, attributes={})
        return bit, (pins['A'], 0, caps[cells[name]['type'], 'A'])

    for cell in list(cells.values()):
        for pin, bits in cell['connections'].items():
            if cell['port_directions'][pin] != 'input':
                continue
            for i, source in enumerate(bits):
                if source == clk or isinstance(source, str):
                    continue
                if cell['type'].startswith('sram22_'):
                    bits[i], sink = buffer(source, 4)
                else:
                    sink = bits, i, caps[cell['type'], pin]
                loads[source].append(sink)
    for name, port in top['ports'].items():
        if port['direction'] == 'output':
            for i, source in enumerate(port['bits']):
                port['bits'][i], sink = buffer(source, 1)
                nets[name]['bits'][i] = port['bits'][i]
                loads[source].append(sink)

    # ABC inserts trees up to ten loads per branch. Resize existing buffers
    # directly, then split remaining high-fanout nets (including Q and ports).
    for cell in list(cells.values()):
        ref = cell['type']
        if ref.startswith(('sky130_fd_sc_hd__clkbuf_', 'sky130_fd_sc_hd__buf_')):
            source = cell['connections']['X'][0]
            if 4 <= len(loads[source]) <= 12:
                cell['type'] = f'sky130_fd_sc_hd__buf_{strength(loads[source])}'
                del loads[source]
    for source, sinks in loads.items():
        while len(sinks) > limit:
            roots = []
            for start in range(0, len(sinks), 10):
                branch = sinks[start:start+10]
                size = strength(branch)
                bit, root = buffer(source, min(size, 2) if len(branch) <= 4 else size)
                for bits, i, _ in branch:
                    bits[i] = bit
                roots.append(root)
            sinks = roots
    (directory / 'buffered.json').write_text(json.dumps(design))
