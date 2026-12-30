# Build the board check and load it. It needs no wires.
#   vivado -mode batch -source board_check.tcl
set here [file normalize [file dirname [info script]]]
set out [file normalize [file join $here .. build check]]
file mkdir $out
cd $out

read_verilog [file join $here board_check.v]
synth_design -top board_check -part xc7z020clg400-1
create_clock -name sysclk -period 8.000 [get_ports sysclk]

# The same pins as zybo_z7_20.xdc.
foreach {port pin} {
    sysclk K17  eth_rst_b E17  btn[0] K18  sw[0] G15  sw[1] P15
    led[0] M14  led[1] M15  led[2] G14  led[3] D18
    led6_r V16  led6_g F17  led6_b M17
} {
    set_property -dict [list PACKAGE_PIN $pin IOSTANDARD LVCMOS33] [get_ports $port]
}

opt_design
place_design
route_design
set bit [file join $out board_check.bit]
write_bitstream -force $bit
puts "Built $bit"

open_hw_manager
connect_hw_server
open_hw_target
set device [lindex [get_hw_devices xc7z020*] 0]
current_hw_device $device
set_property PROGRAM.FILE $bit $device
program_hw_devices $device
puts "Loaded $bit"
close_hw_manager
