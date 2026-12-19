# Run one PVT corner on the common mapped netlist.
set corner $::env(RX_STA_CORNER)
set stdlib $::env(RX_STA_STDLIB)
set results $::env(RX_STA_REPORTS)
set here [file dirname [file normalize [info script]]]
read_liberty $stdlib
foreach macro {sram22_512x32m4w8 sram22_256x32m4w8} {
    read_liberty libs/${macro}_${corner}.lib
}
read_verilog mapped.v
if {![link_design -no_black_boxes rx_top]} { error "Could not link rx_top" }
# Retain library pin capacitances and output load.
# No SPEF, SDF, or propagated clock is used.
set_load 0 [get_nets *]
read_sdc $here/rx_top.sdc
if {[info exists ::env(RX_STA_DRIVE_RST)]} {
    set_driving_cell -lib_cell sky130_fd_sc_hd__buf_4 -pin X -from_pin A \
        -input_transition_rise 0.138 -input_transition_fall 0.138 [get_ports rst]
}
if {[string match *_wire $results]} {
    set unit [expr {$::env(RX_STA_WIRE_FF) / 1000.0}]
    foreach net [get_nets *] {
        if {[get_full_name $net] eq "clk"} { continue }
        set iter [$net connected_pin_iterator]
        set count -1
        while {[$iter has_next]} {
            $iter next
            incr count
        }
        $iter finish
        if {$count > 0} { set_load [expr {$unit * $count}] $net }
    }
}
report_units
puts "input bits [llength $data_inputs], output bits [llength [all_outputs]]"
puts "register/macro cells [llength [all_registers -cells]], clock pins [llength [all_registers -clock_pins]], data pins [llength [all_registers -data_pins]]"
puts "nets [llength [get_nets *]], leaf instances [llength [get_cells *]]"
puts "check_setup passed: [check_setup -verbose]"
report_parasitic_annotation
report_disabled_edges > $results/disabled_edges.rpt
report_net -digits 6 rst > $results/reset_net.rpt
report_net -digits 6 clk > $results/clock_net.rpt

set rake gen_shared_rake_sram.u_rake_sram
set vit u_viterbi.gen_unified_sram.u_viterbi_sram
set ff [get_cells -filter {ref_name == sky130_fd_sc_hd__dfxtp_1} *]
set ff_d [get_pins -of_objects $ff -filter {name == D}]
set ff_clk [get_pins -of_objects $ff -filter {name == CLK}]
puts "DFF clock pins [llength $ff_clk], DFF data pins [llength $ff_d]"
set rake_out [get_pins ${rake}/dout*]
set rake_in [get_pins [list ${rake}/addr* ${rake}/din* ${rake}/wmask* ${rake}/ce ${rake}/we]]
set vit_out [get_pins ${vit}/dout*]
set vit_in [get_pins [list ${vit}/addr* ${vit}/din* ${vit}/wmask* ${vit}/ce ${vit}/we]]
puts "rake inputs [llength $rake_in], outputs [llength $rake_out]"
puts "viterbi inputs [llength $vit_in], outputs [llength $vit_out]"
# Audit representative timing graph edges for every instantiated standard cell type.
set representatives [dict create]
foreach cell [get_cells *] {
    dict set representatives [get_property $cell ref_name] $cell
}
foreach ref [lsort [dict keys $representatives]] {
    if {![string match sky130_fd_sc_hd__* $ref]} { continue }
    set cell [dict get $representatives $ref]
    puts "ARC_AUDIT $ref [get_full_name $cell]"
    foreach pin [get_pins -of_objects $cell -filter {direction == input}] {
        report_edges -from $pin -digits 6
    }
}
foreach instance [list $rake $vit] {
    report_instance $instance
    report_edges -from [get_pins ${instance}/clk] -digits 6
    foreach pin [get_pins ${instance}/dout*] {
        set net [get_nets -of_objects $pin]
        puts "SRAM_OUTPUT [get_full_name $pin]"
        report_net -digits 6 [get_full_name $net]
    }
}
# Include every endpoint once for native WNS/TNS and an independent endpoint census.
set summary [open $results/metrics.tsv w]
puts $summary "type\twns_ns\ttns_ns\tviolating_endpoints\treported_endpoints"
foreach type {max min} {
    report_worst_slack -$type -digits 6
    report_tns -$type -digits 6
    set count [sta::endpoint_violation_count $type]
    puts "$type violating endpoints: $count"
    set paths [find_timing_paths -path_delay $type -group_path_count 20000 -endpoint_path_count 1]
    set fd [open $results/endpoints_${type}.tsv w]
    puts $fd "startpoint\tendpoint\tslack_ns"
    foreach path $paths {
        set from [get_full_name [get_property $path startpoint]]
        set to [get_full_name [get_property $path endpoint]]
        puts $fd "$from\t$to\t[get_property $path slack]"
    }
    close $fd
    # OpenSTA's internal scalar slack commands return SI seconds.
    puts $summary "$type\t[expr {[sta::worst_slack_cmd $type]*1e9}]\t[expr {[sta::total_negative_slack_cmd $type]*1e9}]\t$count\t[llength $paths]"
}
close $summary
report_clock_min_period
report_clock_min_period -include_port_paths

# Report major path classes separately to isolate I/O assumptions and macro arcs.
proc paths {name args} {
    global results
    foreach type {max min} {
        report_checks {*}$args -path_delay $type -group_path_count 5 -endpoint_path_count 1 \
            -format full_clock_expanded -fields {capacitance slew fanout input_pin net} \
            -digits 6 -no_line_splits > $results/${name}_${type}.rpt
        report_checks {*}$args -path_delay $type -group_path_count 1 -endpoint_path_count 1 \
            -format json > $results/${name}_${type}.json
    }
}
paths overall
paths dff_to_dff -from $ff_clk -to $ff_d
paths input_to_sequential -from $data_inputs -to [all_registers -data_pins]
paths sequential_to_output -from [all_registers -clock_pins] -to [all_outputs]
paths input_to_output -from $data_inputs -to [all_outputs]
paths reset -from [get_ports rst]
paths rake_read -through $rake_out -to $ff_d
paths rake_write -from $ff_clk -to $rake_in
paths rake_input -to $rake_in
paths viterbi_read -through $vit_out -to $ff_d
paths viterbi_write -from $ff_clk -to $vit_in
paths viterbi_input -to $vit_in
paths rake_to_rake -through $rake_out -to $rake_in
paths viterbi_to_viterbi -through $vit_out -to $vit_in
# Check for paths with no constraints independently from check_setup.
report_checks -unconstrained -path_delay min_max -group_path_count 5 \
    -format end -digits 6 -no_line_splits > $results/unconstrained.rpt

foreach check {max_slew max_capacitance max_fanout min_pulse_width min_period recovery removal} {
    report_check_types -$check -digits 6 -no_line_splits > $results/${check}.rpt
    report_check_types -$check -violators -digits 6 -no_line_splits > $results/${check}_violators.rpt
}
puts "slew violations [sta::max_slew_violation_count]"
puts "capacitance violations [sta::max_capacitance_violation_count]"
puts "fanout violations [sta::max_fanout_violation_count]"
puts "STA_COMPLETE"
