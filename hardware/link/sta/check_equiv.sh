#!/usr/bin/env bash
# Prove that mapped.json of a "run.py --mapping timing" directory equals the logic before ABC.
# Usage: check_equiv.sh <run directory> <new output directory> [number of mutants]
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
run=$(cd "$1" && pwd)
mkdir -p "$2"
out=$(cd "$2" && pwd)
cd "$run"
sed '/^abc /,$d' synth.ys > "$out/gold.ys"
echo "write_json $out/gold.json" >> "$out/gold.ys"
yosys -Q -q -s "$out/gold.ys" > "$out/gold.log" 2>&1
cd "$out"
yosys -Q -q -p "read_liberty -ignore_miss_func $run/libs/sky130_fd_sc_hd__tt_025C_1v80.lib; write_verilog -noattr cells.v" > cells.log 2>&1
to_blif() {
    yosys -Q -q -p "read_json $1.json; read_verilog cells.v; hierarchy -top rx_top; proc; flatten; opt_clean; techmap; abc -g AND; opt_clean; write_blif $1.blif" > "$1.log" 2>&1
}
compare() { yosys-abc -c "cec gold_cut.blif $1.blif" 2>&1 | grep -iE 'equivalent|error|undecided' | head -1; }
python3 "$here/cut.py" gold.json gold_cut.json
python3 "$here/cut.py" "$run/mapped.json" gate.json
to_blif gold_cut
to_blif gate
result=$(compare gate)
echo "mapped netlist: $result"
for ((k = 1; k <= ${3:-0}; k++)); do
    python3 "$here/cut.py" "$run/mapped.json" "mutant$k.json" "$k" > /dev/null
    to_blif "mutant$k"
    echo "mutant $k: $(compare "mutant$k")"
done
[[ $result == "Networks are equivalent"* ]]
