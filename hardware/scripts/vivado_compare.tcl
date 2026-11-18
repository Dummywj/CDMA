# Run with vivado -mode batch -nolog -nojournal -source hardware/scripts/vivado_compare.tcl
# Pass -tclargs <output-directory> ?<part>? to override the defaults.
if {$argc > 2} {
    error "Usage: vivado -mode batch -source vivado_compare.tcl -tclargs ?output-directory? ?part?"
}

set hardware_dir [file dirname [file dirname [file normalize [info script]]]]
set output_dir [file join [file dirname $hardware_dir] results vivado-width-search]
set part xc7a100tcsg324-1
if {$argc >= 1} {
    set output_dir [file normalize [lindex $argv 0]]
}
if {$argc == 2} {
    set part [lindex $argv 1]
}
if {[llength [get_parts -quiet $part]] != 1} {
    error "Vivado part $part is unavailable"
}
set_param general.maxThreads 2
file mkdir $output_dir

set rtl_dir [file join $hardware_dir rtl]
set rtl_sources [lsort [glob -directory $rtl_dir *.sv]]
set defines_file [open [file join $hardware_dir optimization selected_defines.txt] r]
set selected_defines [split [string trim [read $defines_file]]]
close $defines_file

foreach top {cdma_tx_shaper cdma_receiver} {
    foreach {preset defines} [list baseline {} selected $selected_defines] {
        create_project -in_memory -part $part
        add_files -norecurse $rtl_sources
        set_property include_dirs [list $rtl_dir] [current_fileset]
        set_property verilog_define $defines [current_fileset]
        synth_design -top $top -part $part -mode out_of_context
        report_utilization -file [file join $output_dir ${top}_${preset}.rpt]
        close_project
    }
}
