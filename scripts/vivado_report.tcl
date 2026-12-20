# Vivado batch run: synthesise and route top (FIFO + Z-Verifier) for the Nexys Video part.
# From the repo root:  vivado -mode batch -source scripts/vivado_report.tcl
set part xc7a200tsbg484-1
set out  results/vivado
file mkdir $out

# 100 MHz clock as an XDC file, so synthesis sees the constraint too.
set xdc [file join $out clk.xdc]
set f [open $xdc w]
puts $f {create_clock -name clk -period 10.000 [get_ports clk]}
close $f

# Out of context: the ports need no pins, we only want resources and internal timing.
read_verilog -sv {hw/rtl/fifo.sv hw/rtl/z_verifier.sv hw/rtl/top.sv}
read_xdc $xdc
synth_design -top top -part $part -mode out_of_context

# Place and route, then the reports the CV needs: resources, how the depth RAM was built, timing.
opt_design
place_design
route_design
report_utilization -file $out/utilization.rpt
report_utilization -hierarchical -file $out/utilization_hier.rpt
report_ram_utilization -file $out/ram.rpt
report_timing_summary -max_paths 5 -file $out/timing.rpt
