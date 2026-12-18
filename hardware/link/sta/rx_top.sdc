# Single-clock, pre-layout timing assumptions (ns and pF).
create_clock -name clk -period [expr {1000.0 / 78.6432}] [get_ports clk]
set_clock_transition 0.138 [get_clocks clk]
set_clock_uncertainty -setup 0.200 [get_clocks clk]
set_clock_uncertainty -hold 0.100 [get_clocks clk]

# Assume synchronous board/interface timing, including synchronous reset.
# Ideal external drivers impose the specified slew regardless of fanout.
set data_inputs [get_ports -filter {direction == input && name != clk} *]
set_input_delay -clock clk -max 2.000 $data_inputs
set_input_delay -clock clk -min 0.200 $data_inputs
set_input_transition 0.138 $data_inputs
set_output_delay -clock clk -max 2.000 [all_outputs]
set_output_delay -clock clk -min -0.200 [all_outputs]
set_load -pin_load 0.020 [all_outputs]
# No false paths, multicycle paths, case analysis, or propagated clock.
