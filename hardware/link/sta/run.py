#!/usr/bin/env python3
"""Reproduce the final_rx two-SRAM mapping and run pre-layout OpenSTA."""

import argparse
import base64
import concurrent.futures
import hashlib
import json
import os
import re
from pathlib import Path
import subprocess
import sys
import urllib.request

from buffer import buffer_netlist

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
RTL = ROOT / 'hardware/link/rtl'
WIDTHS = ROOT / 'hardware/link/widths/final_rx.json'
TT = 'tt_025C_1v80'
SS = 'ss_100C_1v60'
FF = 'ff_n40C_1v95'
STD = 'sky130_fd_sc_hd__'
MACROS = ('sram22_256x32m4w8', 'sram22_512x32m4w8')
ORFS = ('https://raw.githubusercontent.com/The-OpenROAD-Project/OpenROAD-flow-scripts/'
        '202c7fccbce32e86db899c54b0a0f0484f869cc3/flow/platforms/sky130hd/lib/')
ARCHIVE = ('https://foss-eda-tools.googlesource.com/third_party/shuttle/sky130/mpw-005/slot-011/+'
           '/3a076350716fa07ce6182ce1107a8284f649581e/pdks/sky130A/libs.ref/sky130_fd_sc_hd/lib/')
SRAM = ('https://raw.githubusercontent.com/ucb-substrate/sram22_sky130_macros/'
        'de0a9a7cdabf941c807a5ab35864f80d97fccfea/')
# Pin the original mapping library and the matched PVT libraries by Git blob ID.
# The archive TT run cross-checks the different distribution of the HD library.
SOURCES = {
    STD + TT + '.lib': (ORFS + STD + TT + '.lib', '5773657fe730d984ac06726d0addfdad80395b9b'),
    'archive_' + STD + TT + '.lib': (ARCHIVE + STD + TT + '.lib?format=TEXT', '9e40bd357a37df6acff7b5781fdcfa044f48d771'),
    STD + SS + '.lib': (ARCHIVE + STD + SS + '.lib?format=TEXT', 'bcbbe6cef3b5599b035b9d4ec1368bf9258c27c1'),
    STD + FF + '.lib': (ARCHIVE + STD + FF + '.lib?format=TEXT', '44fec32979496ac63da3d750c26345aff75ca442'),
}
SRAM_BLOBS = {
    MACROS[0]: ('00677d8edbb0bbe4bd4c993f149fb1fe3760f497', '244571faa578922ffe5ed4615bf684363fd025e6',
                'd0202fb5745de11ca79de0d02e4ce802caedc713', '55443bb4bfa022cdcc18d71520896bf497b33ace'),
    MACROS[1]: ('34d74cff7e63f1b7c3d2c0e5290e46898d4fbec9', '75a68ad3e9c9e9899ab5f7e9c07ed5315e6301df',
                'd6b19cff97c80396ceb608ab0e59a440c7c01a43', '44f522ae9d931eabb7163b07295a41f24e3fb8fb'),
}
for macro, blobs in SRAM_BLOBS.items():
    for suffix, blob in zip(('.lef', f'_{TT}.lib', f'_{SS}.lib', f'_{FF}.lib'), blobs):
        name = macro + suffix
        SOURCES[name] = (f'{SRAM}{macro}/{name}', blob)

RTL_FILES = ('fx_primitives', 'rx_pn_gen', 'rx_agc', 'rx_mf', 'rx_delay_buf',
             'rx_searcher', 'rx_fingers', 'rx_pilot_ma', 'rx_mrc_deint', 'rx_viterbi', 'rx_top')


def get_library(name, output, cache):
    url, expected = SOURCES[name]
    if cache and (cache / name).is_file():
        data = (cache / name).read_bytes()
    else:
        with urllib.request.urlopen(url, timeout=180) as response:
            data = response.read()
        if url.endswith('?format=TEXT'):
            data = base64.b64decode(data)
    blob = hashlib.sha1(f'blob {len(data)}\0'.encode() + data).hexdigest()
    if blob != expected:
        raise ValueError(f'{name}: expected blob {expected}, got {blob}')
    (output / 'libs' / name).write_bytes(data)
    return {'url': url, 'git_blob': blob, 'sha256': hashlib.sha256(data).hexdigest()}


def run_logged(command, cwd, log, env=None):
    with log.open('w') as stream:
        subprocess.run(command, cwd=cwd, stdout=stream, stderr=subprocess.STDOUT, env=env, check=True)


def run_corner(output, label, corner, stdlib):
    reports = output / label
    reports.mkdir()
    env = dict(os.environ, RX_STA_CORNER=corner, RX_STA_STDLIB=f'libs/{stdlib}', RX_STA_REPORTS=label)
    run_logged(['sta', '-threads', '1', '-no_init', '-exit', str(HERE / 'analyze.tcl')], output, reports / 'sta.log', env)
    log = (reports / 'sta.log').read_text()
    if 'STA_COMPLETE' not in log or any(line.startswith('Error') for line in log.splitlines()):
        raise RuntimeError(f'STA incomplete: {reports / "sta.log"}')
    print(f'Completed {label}', flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--widths', type=Path, default=WIDTHS, help='Receiver width table')
    parser.add_argument('--output', type=Path, required=True, help='New results directory')
    parser.add_argument('--lib-dir', type=Path, help='Optional cache of pinned library files')
    parser.add_argument('--reference', type=Path, help='Optional existing directory with mapped.json and stat.json')
    parser.add_argument('--mapping', choices=['area', 'timing'], default='area')
    parser.add_argument('--rtl-dir', type=Path, default=RTL, help='RTL snapshot for baseline comparisons')
    parser.add_argument('--fanout', type=int, default=3, help='Direct fanout limit for small gates')
    parser.add_argument('--drive', type=int, choices=(1, 2, 4), default=1, help='Fanout tree buffer strength')
    parser.add_argument('--allow-maj3', action='store_true', help='Allow ABC to map ripple chains to maj3')
    parser.add_argument('--wire-ff', type=float, default=2.0, help='Additional fF per sink for wire corners')
    parser.add_argument('--ss-only', action='store_true', help='Quick iteration without full audit')
    args = parser.parse_args()
    if args.fanout < 2 or args.wire_ff < 0:
        parser.error('Invalid fanout or wire capacitance')
    timing = args.mapping == 'timing'
    rtl = args.rtl_dir.resolve()
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=False)
    (output / 'libs').mkdir()
    with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
        metadata = dict(zip(SOURCES, pool.map(lambda name: get_library(name, output, args.lib_dir), SOURCES)))
    manifest = {
        'git_commit': subprocess.check_output(['git', 'rev-parse', 'HEAD'], cwd=ROOT, text=True).strip(),
        'yosys': subprocess.check_output(['yosys', '-V'], text=True).strip(),
        'opensta': subprocess.check_output(['sta', '-version'], text=True).strip(),
        'width_table_sha256': hashlib.sha256(args.widths.read_bytes()).hexdigest(),
        'rtl_sha256': {p.name: hashlib.sha256(p.read_bytes()).hexdigest() for p in sorted(rtl.glob('*.sv*'))},
        'analysis_files_sha256': {p.name: hashlib.sha256(p.read_bytes()).hexdigest() for p in sorted(HERE.glob('*')) if p.is_file()},
        'libraries': metadata,
        'drive': args.drive, 'allow_maj3': args.allow_maj3,
        'mapping': args.mapping, 'fanout': args.fanout, 'wire_ff': args.wire_ff,
    }
    (output / 'manifest.json').write_text(json.dumps(manifest, indent=2) + '\n')
    subprocess.run([sys.executable, str(ROOT / 'hardware/link/scripts/gen_width_pkg.py'), str(args.widths),
                    '-o', str(output / 'link_width_pkg.svh')], check=True)
    tt_lib = f'libs/{STD}{TT}.lib'
    commands = [f'read_verilog -sv -DSYNTHESIS -DLINK_SRAM22 -I. -I"{rtl}" "{rtl / (name + ".sv")}"'
                for name in RTL_FILES]
    commands += ['hierarchy -check -top rx_top', 'synth -top rx_top -flatten']
    # Use the baseline TT area column for all netlists.
    reports = [f'tee -o stat.json stat -json -liberty "{tt_lib}"', 'write_json mapped.json',
               f'stat -liberty "{tt_lib}"', 'write_verilog -noattr -norename mapped.v']
    checks = ['check -assert', 'write_json checked.json']
    if timing:
        library = f'libs/{STD}{SS}.lib'
        # Exclude power-domain cells and avoid serial majority-gate carry paths.
        exclude = 'lpflow' if args.allow_maj3 else '(?:lpflow|maj3)'
        abc_lib = re.sub(rf'^    cell \("{STD}{exclude}_.*?^    }}', '',
                         (output / library).read_text(), flags=re.M | re.S)
        (output / 'logic.lib').write_text(abc_lib)
        (output / 'abc.constr').write_text(f'set_driving_cell {STD}buf_2\nset_load 5\n')
        commands += [
            f'dfflibmap -liberty "{library}"', 'abc -D 12715 -constr abc.constr -liberty logic.lib',
            'opt_clean', f'read_liberty -lib "{library}"', 'write_json raw.json']
        finish = ['read_json buffered.json', *reports, *checks]
    else:
        commands += [f'dfflibmap -liberty "{tt_lib}"', f'abc -fast -liberty "{tt_lib}"', 'opt_clean',
                     *reports, f'read_liberty -lib "{tt_lib}"', *checks]
    (output / 'synth.ys').write_text('\n'.join(commands) + '\n')
    run_logged(['yosys', '-Q', '-T', '-s', 'synth.ys'], output, output / 'yosys.log')
    if timing:
        buffer_netlist(output, args.fanout, args.drive, args.wire_ff)
        (output / 'finish.ys').write_text('\n'.join(finish) + '\n')
        run_logged(['yosys', '-Q', '-T', '-s', 'finish.ys'], output, output / 'finish.log')
    print('Completed synthesis', flush=True)
    corners = [('tt', TT, STD + TT + '.lib'), ('ss', SS, STD + SS + '.lib'),
               ('ff', FF, STD + FF + '.lib'), ('tt_archive', TT, 'archive_' + STD + TT + '.lib')]
    if timing:
        os.environ['RX_STA_DRIVE_RST'] = '1'
    if args.wire_ff:
        os.environ['RX_STA_WIRE_FF'] = str(args.wire_ff)
        corners.extend([(label + '_wire', corner, stdlib) for label, corner, stdlib in corners[:3]])
    if args.ss_only:
        run_corner(output, *corners[5 if args.wire_ff else 1])
        return
    with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
        futures = [pool.submit(run_corner, output, *corner) for corner in corners]
        for future in futures:
            future.result()
    command = [sys.executable, str(HERE / 'summarize.py'), str(output)]
    if args.reference:
        command.extend(['--reference', str(args.reference.resolve())])
    subprocess.run(command, check=True)


if __name__ == '__main__':
    main()
