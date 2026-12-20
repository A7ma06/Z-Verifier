# Build one Nexys Video bitstream of board_top.
# From the repo root:  vivado -mode batch -source scripts/build_board.tcl -tclargs <BUG> <RAM> [ILA]
# or in the Vivado Tcl Shell:  set argv {0 0}; source scripts/build_board.tcl
#   BUG 0 clean, 1 stale read;  RAM 0 LUT RAM, 1 block RAM;  ILA 1 (default) adds the logic analyser
set bug  [lindex $argv 0]
set ram  [lindex $argv 1]
set ila  [expr {[llength $argv] > 2 ? [lindex $argv 2] : 1}]
set part xc7a200tsbg484-1
set out  results/board/bug${bug}_ram${ram}
file mkdir $out/ip
catch {close_project}
create_project -in_memory -part $part

# ILA core: probe widths match the ila_0 instance in board_top.sv.
if {$ila} {
    create_ip -name ila -vendor xilinx.com -library ip -module_name ila_0 -dir $out/ip
    set_property -dict [list CONFIG.C_NUM_OF_PROBES {10} CONFIG.C_DATA_DEPTH {1024} \
        CONFIG.C_PROBE0_WIDTH {1} CONFIG.C_PROBE1_WIDTH {1} CONFIG.C_PROBE2_WIDTH {1} \
        CONFIG.C_PROBE3_WIDTH {1} CONFIG.C_PROBE4_WIDTH {1} CONFIG.C_PROBE5_WIDTH {12} \
        CONFIG.C_PROBE6_WIDTH {16} CONFIG.C_PROBE7_WIDTH {1} CONFIG.C_PROBE8_WIDTH {16} \
        CONFIG.C_PROBE9_WIDTH {3}] [get_ips ila_0]
    generate_target all [get_ips ila_0]
    synth_ip [get_ips ila_0]
}

# The same RTL the formal checks and sims ran on, plus the UART wrapper and pins.
read_verilog -sv {hw/rtl/fifo.sv hw/rtl/depth_test.sv hw/rtl/top.sv
                  hw/board/uart_rx.sv hw/board/uart_tx.sv hw/board/board_top.sv}
read_xdc hw/board/nexys_video.xdc
set defines [expr {$ila ? {-verilog_define ILA} : {}}]
synth_design -top board_top -part $part -generic BUG=$bug -generic RAM=$ram {*}$defines

opt_design
place_design
route_design
report_utilization -file $out/utilization.rpt
report_utilization -hierarchical -file $out/utilization_hier.rpt
report_ram_utilization -file $out/ram.rpt
report_timing_summary -max_paths 5 -file $out/timing.rpt
write_bitstream -force $out/board.bit
if {$ila} {
    write_debug_probes -force $out/board.ltx
}
puts "built $out/board.bit"
