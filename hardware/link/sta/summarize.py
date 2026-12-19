#!/usr/bin/env python3
"""Audit mapped connectivity and summarize OpenSTA reports without altering them."""

import argparse
from collections import Counter, defaultdict
import csv
import json
import math
from pathlib import Path
import re


def write_tsv(path, header, rows):
    with path.open('w', newline='') as stream:
        writer = csv.writer(stream, delimiter='\t', lineterminator='\n')
        writer.writerow(header)
        writer.writerows(rows)


def read_tsv(path):
    with path.open(newline='') as stream:
        return list(csv.DictReader(stream, delimiter='\t'))


def indexed(name, bits, index):
    return name if len(bits) == 1 else f'{name}[{index}]'


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('output', type=Path)
    parser.add_argument('--reference', type=Path)
    args = parser.parse_args()
    root = args.output
    top = json.loads((root / 'checked.json').read_text())['modules']['rx_top']
    cells = top['cells']
    names = defaultdict(list)
    for name, net in top['netnames'].items():
        if not net['hide_name']:
            for i, bit in enumerate(net['bits']):
                offset = net.get('offset', 0)
                index = offset + (len(net['bits']) - i - 1 if net.get('upto') else i)
                names[bit].append(indexed(name, net['bits'], index))

    def aliases(bit):
        return '|'.join(sorted(names[bit], key=lambda n: (not n.startswith('u_'), n)))

    def path_alias(pin):
        instance, sep, _ = pin.rpartition('/')
        if sep and instance in cells and cells[instance]['type'] == 'sky130_fd_sc_hd__dfxtp_1':
            return aliases(cells[instance]['connections']['Q'][0]) or pin
        return pin

    def module(pin):
        alias = path_alias(pin).split('|')[0]
        if alias.startswith('u_') or alias.startswith('gen_shared_rake_sram.'):
            return alias.split('.')[0]
        if '/' not in pin and not pin.startswith('$'):
            return 'port'
        if alias != pin:
            return 'rx_top'
        return 'unidentified'

    drivers = defaultdict(list)
    loads = defaultdict(list)
    constants = []
    for name, port in top['ports'].items():
        dest = drivers if port['direction'] == 'input' else loads
        for index, bit in enumerate(port['bits']):
            dest[bit].append(indexed(name, port['bits'], index))
    for name, cell in cells.items():
        for pin, bits in cell['connections'].items():
            dest = drivers if cell['port_directions'][pin] == 'output' else loads
            for index, bit in enumerate(bits):
                label = f'{name}/{indexed(pin, bits, index)}'
                if isinstance(bit, str):
                    constants.append((label, bit, cell['port_directions'][pin]))
                else:
                    dest[bit].append(label)
    undriven = sorted(set(loads) - set(drivers))
    multiple = {bit: pins for bit, pins in drivers.items() if len(pins) > 1}
    unused = sorted(set(drivers) - set(loads))
    write_tsv(root / 'fanout.tsv', ['bit_id', 'loads', 'driver', 'public_aliases'],
              ((bit, len(loads[bit]), '|'.join(pins), aliases(bit))
               for bit, pins in sorted(drivers.items(), key=lambda item: (-len(loads[item[0]]), item[0]))))
    stat = json.loads((root / 'stat.json').read_text())['modules']['\\rx_top']
    macros = {}
    types = Counter(cell['type'] for cell in cells.values())
    for name, cell in cells.items():
        ref = cell['type']
        if ref.startswith('sram22_'):
            lef = (root / 'libs' / (ref + '.lef')).read_text()
            dimensions = re.search(r'\bSIZE\s+([\d.]+)\s+BY\s+([\d.]+)', lef)
            area = math.prod(map(float, dimensions.groups()))
            macros[name] = {'type': ref, 'area_um2': area,
                            'dout_fanout': [len(loads[bit]) for bit in cell['connections']['dout']]}
    audit = {'cell_count': sum(types.values()), 'cell_types': dict(types),
             'standard_cell_area_um2': stat['area'], 'macro_instances': macros,
             'total_area_um2': stat['area'] + sum(m['area_um2'] for m in macros.values()),
             'undriven_bits': undriven, 'multiple_drivers': multiple, 'unused_driven_bits': unused,
             'constant_cell_pins': constants, 'memory_count': stat['num_memories'], 'process_count': stat['num_processes']}
    if args.reference:
        prior = json.loads((args.reference / 'mapped.json').read_text())['modules']['rx_top']
        current = json.loads((root / 'mapped.json').read_text())['modules']['rx_top']
        old_stat = json.loads((args.reference / 'stat.json').read_text())['modules']['\\rx_top']
        audit['reference'] = {'path': str(args.reference), 'cells_equal': prior['cells'] == current['cells'],
                              'netnames_equal': prior['netnames'] == current['netnames'], 'stat_equal': old_stat == stat}
    (root / 'netlist_audit.json').write_text(json.dumps(audit, indent=2) + '\n')
    assert len(macros) == 2 and Counter(m['type'] for m in macros.values()) == {
        'sram22_256x32m4w8': 1, 'sram22_512x32m4w8': 1}
    assert not undriven and not multiple
    assert not stat['num_memories'] and not stat['num_processes']

    expected_endpoints = set()
    for name, port in top['ports'].items():
        if port['direction'] == 'output':
            expected_endpoints.update(indexed(name, port['bits'], i) for i in range(len(port['bits'])))
    for name, cell in cells.items():
        if cell['type'] == 'sky130_fd_sc_hd__dfxtp_1':
            # OpenSTA has no data arrival at a literal constant. Keep every
            # such tie in constant_cell_pins and check all other D pins.
            if cell['connections']['D'][0] not in ('0', '1'):
                expected_endpoints.add(name + '/D')
        elif name in macros:
            for pin, bits in cell['connections'].items():
                if cell['port_directions'][pin] == 'input' and pin != 'clk':
                    expected_endpoints.update(f'{name}/{indexed(pin, bits, i)}'
                                              for i, bit in enumerate(bits) if not isinstance(bit, str))

    metric_rows = []
    electrical_rows = []
    macro_input_rows = []
    macro_output_rows = []
    path_rows = []
    group_rows = []
    labels = ['tt', 'ss', 'ff', 'tt_archive']
    if (root / 'ss_wire').exists():
        labels.extend(['tt_wire', 'ss_wire', 'ff_wire'])
    for label in labels:
        directory = root / label
        log = (directory / 'sta.log').read_text()
        # The representative arcs and macro checks must exist in the actual timing graph.
        audited_types = set(re.findall(r'^ARC_AUDIT (\S+)', log, flags=re.M))
        assert audited_types == {ref for ref in types if ref.startswith('sky130_fd_sc_hd__')}
        assert len(re.findall(r'^clk -> dout\[\d+\] Reg Clk to Q$', log, flags=re.M)) == 64
        assert len(re.findall(r'^clk -> .* setup$', log, flags=re.M)) == 95
        assert len(re.findall(r'^clk -> .* hold$', log, flags=re.M)) == 95
        output_records = re.split(r'^SRAM_OUTPUT (\S+)\n', log, flags=re.M)
        assert len(output_records) == 129
        for pin, record in zip(output_records[1::2], output_records[2::2]):
            cap = re.search(r'Pin capacitance: ([\d.]+)(?:-([\d.]+))?', record)
            wire_cap = re.search(r'Wire capacitance: ([\d.]+)', record)
            load_count = re.search(r'Number of loads: (\d+)', record)
            macro_output_rows.append((label, pin, load_count[1], cap[1], cap[2] or cap[1], wire_cap[1]))
        for m in read_tsv(directory / 'metrics.tsv'):
            mode = m['type']
            endpoints = read_tsv(directory / f'endpoints_{mode}.tsv')
            assert len({row['endpoint'] for row in endpoints}) == len(endpoints) == int(m['reported_endpoints'])
            assert {row['endpoint'] for row in endpoints} == expected_endpoints
            slacks = [float(row['slack_ns']) for row in endpoints]
            assert int(m['violating_endpoints']) == sum(s < 0 for s in slacks)
            assert abs(float(m['wns_ns']) - min(slacks)) < 0.001
            assert abs(float(m['tns_ns']) - sum(min(s, 0) for s in slacks)) < 0.1
            groups = defaultdict(list)
            input_groups = defaultdict(list)
            for row in endpoints:
                instance, _, pin = row['endpoint'].rpartition('/')
                if instance in macros:
                    input_groups[instance, pin.split('[')[0]].append(row)
            for (instance, pin), rows in sorted(input_groups.items()):
                worst = min(rows, key=lambda row: float(row['slack_ns']))
                macro_input_rows.append((label, mode, instance, pin, len(rows), worst['slack_ns'],
                                         worst['startpoint'], path_alias(worst['startpoint']), worst['endpoint']))
            for row in endpoints:
                groups[module(row['endpoint'])].append(float(row['slack_ns']))
            for group, values in sorted(groups.items()):
                group_rows.append((label, mode, group, len(values), min(values), sum(v < 0 for v in values),
                                   sum(min(v, 0) for v in values)))
            metric_rows.append([label, mode, m['wns_ns'], m['tns_ns'], m['violating_endpoints'], m['reported_endpoints']])
        for file in sorted(directory.glob('*_max.json')) + sorted(directory.glob('*_min.json')):
            checks = json.loads(file.read_text())['checks']
            report = file.with_suffix('.rpt').read_text()
            if not checks:
                continue
            check = checks[0]
            slack = re.search(r'(-?[\d.]+)\s+slack \(', report).group(1)
            arrival = re.search(r'(-?[\d.]+)\s+data arrival time', report).group(1)
            required = re.search(r'(-?[\d.]+)\s+data required time', report).group(1)
            start = check['startpoint']
            end = check['endpoint']
            path_rows.append((label, file.stem, slack, arrival, required, start, path_alias(start), end, path_alias(end)))
        match = re.search(r'slew violations (\d+)\ncapacitance violations (\d+)\nfanout violations (\d+)', log)
        if not match:
            raise RuntimeError(f'Missing electrical metrics in {directory}')
        print(label, 'slew/cap/fanout violations:', *match.groups())
        electrical_rows.append((label, *match.groups()))
    write_tsv(root / 'metrics.tsv', ['corner', 'type', 'wns_ns', 'tns_ns', 'violating_endpoints', 'reported_endpoints'], metric_rows)
    write_tsv(root / 'path_summary.tsv', ['corner', 'class', 'slack_ns', 'arrival_ns', 'required_ns', 'startpoint',
                                        'start_alias', 'endpoint', 'end_alias'], path_rows)
    write_tsv(root / 'endpoint_modules.tsv', ['corner', 'type', 'module', 'endpoints', 'wns_ns',
                                            'violating_endpoints', 'tns_ns'], group_rows)
    write_tsv(root / 'electrical.tsv', ['corner', 'slew_violations', 'capacitance_violations', 'fanout_violations'], electrical_rows)
    write_tsv(root / 'macro_input_slacks.tsv', ['corner', 'type', 'instance', 'pin_group', 'endpoints', 'wns_ns',
                                               'startpoint', 'start_alias', 'endpoint'], macro_input_rows)
    write_tsv(root / 'macro_output_loads.tsv', ['corner', 'pin', 'loads', 'min_pin_cap_pf', 'max_pin_cap_pf',
                                               'wire_cap_pf'], macro_output_rows)
    print(f'Connectivity, area, endpoint census and path summaries: {root}')


if __name__ == '__main__':
    main()
