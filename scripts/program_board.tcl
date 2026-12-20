# Program the Nexys Video over its PROG USB port.
# From the repo root:  vivado -mode batch -source scripts/program_board.tcl -tclargs results/board/bug0_ram0/board.bit
# or in the Vivado Tcl Shell:  set argv {results/board/bug0_ram0/board.bit}; source scripts/program_board.tcl
set bit [lindex $argv 0]
catch {disconnect_hw_server}; catch {close_hw_manager}  ;# a server left open from the last run blocks connect
open_hw_manager
connect_hw_server
open_hw_target
set dev [lindex [get_hw_devices xc7a200t*] 0]
current_hw_device $dev
set_property PROGRAM.FILE $bit $dev
set ltx [file rootname $bit].ltx
if {[file exists $ltx]} {
    set_property PROBES.FILE $ltx $dev
}
program_hw_devices $dev
puts "programmed $bit"
close_hw_manager
