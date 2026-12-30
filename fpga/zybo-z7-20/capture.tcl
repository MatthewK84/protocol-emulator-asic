# Record the chip's pins on the board and save them as CSV files.
#   vivado -mode batch -source build.tcl -tclargs 60 ila
#   vivado -mode batch -source capture.tcl
# It loads the board, then asks for BTN0 twice. SW0 and SW1 must be down.
# decode_capture.py reads the two files.

set here [file normalize [file dirname [info script]]]
set out [file join $here build 60-ila]
set bit [file join $out zybo_top.bit]
set ltx [file join $out zybo_top.ltx]
foreach file [list $bit $ltx] {
    if {![file exists $file]} { error "$file not found: run build.tcl with -tclargs 60 ila first" }
}

# A real recording has a row where some output driver is on.
proc check_csv {path} {
    set channel [open $path r]
    set header [split [gets $channel] ,]
    set column [lsearch -glob $header *uio_oe*]
    set rows 0
    set driven 0
    while {[gets $channel line] >= 0} {
        set value [string trim [lindex [split $line ,] $column]]
        if {![string is xdigit -strict $value]} { continue }
        incr rows
        if {[scan $value %x] != 0} { incr driven }
    }
    close $channel
    if {$column < 0 || $driven == 0} { error "$path holds no pin activity" }
    puts "Saved $path: $rows samples"
}

# The two trigger values of uio_oe: only lane 0's TX pin is driven at the start of
# test 1, and SDA alone is pulled low only by an I2C start, in test 7.
proc record {ila out name trigger} {
    set path [file join $out $name.csv]
    file delete $path
    set_property TRIGGER_COMPARE_VALUE $trigger [get_hw_probes *uio_oe* -of_objects $ila]
    run_hw_ila $ila
    puts "\n>>> READY to record $name. Press and release BTN0 now. <<<\n"
    flush stdout
    if {[catch {
        wait_on_hw_ila -timeout 5 $ila
        set data [upload_hw_ila_data $ila]
        write_hw_ila_data -force -csv_file $path $data
        write_hw_ila_data -force [file join $out $name.ila] $data
    } message]} {
        error "no recording of $name. Check that SW0 and SW1 are down, then run this again.\n$message"
    }
    check_csv $path
}

open_hw_manager
connect_hw_server
open_hw_target
set device [lindex [get_hw_devices xc7z020*] 0]
current_hw_device $device
set_property PROGRAM.FILE $bit $device
set_property PROBES.FILE $ltx $device
program_hw_devices $device
refresh_hw_device $device
set ila [lindex [get_hw_ilas -of_objects $device] 0]
if {$ila eq ""} { error "the board has no recorder in it: is $bit the ila build?" }
set_property CONTROL.DATA_DEPTH 32768 $ila
set_property CONTROL.TRIGGER_POSITION 1000 $ila

record $ila $out uart {eq8'h01}
record $ila $out codec {eq8'h02}
puts "\nDone. Both files are in $out"
close_hw_manager
