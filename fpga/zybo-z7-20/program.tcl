# Load the bitstream over the board's USB-JTAG port.
#   vivado -mode batch -source program.tcl -tclargs ?mhz?
set here [file normalize [file dirname [info script]]]
set mhz [expr {[llength $argv] > 0 ? [lindex $argv 0] : 60}]
set bit [file join $here build $mhz zybo_top.bit]
if {![file exists $bit]} { error "$bit not found: run build.tcl first" }
open_hw_manager
connect_hw_server
open_hw_target
set device [lindex [get_hw_devices xc7z020*] 0]
current_hw_device $device
set_property PROGRAM.FILE $bit $device
program_hw_devices $device
puts "Loaded $bit"
close_hw_manager
