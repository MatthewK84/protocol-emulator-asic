# Vivado batch build for the Zybo Z7-20.
#   vivado -mode batch -source build.tcl -tclargs ?mhz? ?ila?
# mhz is 60 (default) or 33. Add "ila" to capture the mark_debug nets.
# Everything lands in build/<mhz>/, or build/<mhz>-ila/ with "ila". A setup or hold failure stops the script
# before the bitstream.

set here [file normalize [file dirname [info script]]]
set root [file normalize [file join $here .. ..]]
set mhz 60
set ila 0
foreach arg $argv {
    if {$arg eq "ila"} { set ila 1 } else { set mhz $arg }
}
switch -- $mhz {
    60 { set clk_div 15 }
    33 { set clk_div 27 }
    default { error "clock must be 60 or 33, not '$mhz'" }
}
set out [file join $here build [expr {$ila ? "$mhz-ila" : $mhz}]]
file mkdir $out

# Vivado points these at its own Python, which breaks any other one.
unset -nocomplain ::env(PYTHONHOME) ::env(PYTHONPATH)
# Windows often has no python3 command, or only a stub that opens the Store.
proc run_python {args} {
    set errors [list]
    foreach name {python3 python py} {
        if {![catch {exec $name {*}$args} msg]} { return $msg }
        lappend errors "$name: $msg"
    }
    error "no Python could run [lindex $args 0]:\n[join $errors \n]"
}
set rom [file join $out selftest.hex]
puts [run_python [file join $here selftest.py] -o $rom]

# src/sram_bb.v is the ASIC macro stub; rtl/sram_bram.v takes its place.
set sources [list]
foreach file [lsort [glob [file join $root src *.v]]] {
    if {[file tail $file] ne "sram_bb.v"} { lappend sources $file }
}
# $readmemh finds selftest.hex in the working directory.
cd $out
# A ROM file that does not load is only a critical warning. Make it stop the build.
set_msg_config -id {Synth 8-4445} -new_severity ERROR
read_verilog $sources
read_verilog [lsort [glob [file join $here rtl *.v]]]
read_xdc [file join $here zybo_z7_20.xdc]

synth_design -top zybo_top -part xc7z020clg400-1 -include_dirs [file join $root src] \
    -generic CLK_DIV=$clk_div

if {$ila} {
    # One probe per marked bus, sampled by the tile clock.
    create_debug_core u_ila ila
    set_property C_DATA_DEPTH 32768 [get_debug_cores u_ila]
    set_property C_TRIGIN_EN false [get_debug_cores u_ila]
    set_property C_TRIGOUT_EN false [get_debug_cores u_ila]
    connect_debug_port u_ila/clk [get_nets clk]
    set index 0
    foreach bus {ui uo uio_in uio_out uio_oe} {
        if {$index > 0} { create_debug_port u_ila probe }
        set nets [lsort -dictionary [get_nets "${bus}\[*\]"]]
        set_property port_width [llength $nets] [get_debug_ports u_ila/probe$index]
        connect_debug_port u_ila/probe$index $nets
        incr index
    }
}

opt_design
place_design
phys_opt_design
route_design

report_utilization -file [file join $out utilization.rpt]
report_timing_summary -file [file join $out timing.rpt]
report_drc -file [file join $out drc.rpt]
report_cdc -file [file join $out cdc.rpt]
write_checkpoint -force [file join $out zybo_top.dcp]

set setup [get_property SLACK [get_timing_paths -setup]]
set hold [get_property SLACK [get_timing_paths -hold]]
if {$setup < 0 || $hold < 0} {
    error "timing failed at $mhz MHz: setup slack $setup ns, hold slack $hold ns. Try -tclargs 33."
}
write_bitstream -force [file join $out zybo_top.bit]
if {$ila} { write_debug_probes -force [file join $out zybo_top.ltx] }
puts "Built [file join $out zybo_top.bit]"
