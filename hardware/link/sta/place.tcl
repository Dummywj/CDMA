# Run from a scratch directory containing the ORFS sky130hd LEFs and setRC.tcl.
set d $::env(RX_STA_DESIGN)
read_lef sky130_fd_sc_hd.tlef
read_lef sky130_fd_sc_hd_merged.lef
foreach f [glob $d/libs/*.lef] { read_lef $f }
foreach f [glob $d/libs/*_ss*.lib] { read_liberty $f }
read_verilog $d/mapped.v
link_design rx_top
read_sdc $::env(RX_STA_SDC)
set_driving_cell -lib_cell sky130_fd_sc_hd__buf_4 -pin X -from_pin A -input_transition_rise 0.138 -input_transition_fall 0.138 [get_ports rst]
initialize_floorplan -die_area {0 0 1100 1100} -core_area {20 20 1080 1080} -site unithd
make_tracks
place_macro -macro_name gen_shared_rake_sram.u_rake_sram -location {45 40} -orientation R0
place_macro -macro_name u_viterbi.gen_unified_sram.u_viterbi_sram -location {605 40} -orientation R0
place_pins -hor_layers met3 -ver_layers met2 -random
source setRC.tcl
global_placement -density 0.60 -disable_timing_driven -disable_routability_driven
detailed_placement
estimate_parasitics -placement
report_checks -path_delay max -fields {net cap slew fanout}
report_worst_slack -max
report_worst_slack -min
report_check_types -max_slew -max_capacitance -violators > electrical.rpt
report_design_area
repair_design
detailed_placement
estimate_parasitics -placement
report_checks -path_delay max -fields {net cap slew fanout}
report_worst_slack -max
report_worst_slack -min
report_design_area
report_check_types -max_slew -max_capacitance -violators > repaired.rpt
write_def placed.def
