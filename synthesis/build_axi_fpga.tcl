
set root [file normalize [file join [file dirname [info script]] ..]]

# FPGA target device
set part xc7a200tfbg676-2

# Separate directories for integrated results
set reports [file join $root benchmarks fpga_axi]
set build [file join $root build vivado_axi]

file mkdir $reports
file mkdir $build

# ----------------------------------------
# Read RTL source files
# ----------------------------------------

read_verilog -sv [file join $root rtl processing_element.sv]
read_verilog -sv [file join $root rtl systolic_array.sv]
read_verilog -sv [file join $root rtl matrix_accelerator.sv]

read_verilog -sv [file join $root rtl axi_lite_slave.sv]
read_verilog -sv [file join $root rtl axi_stream_adapter.sv]
read_verilog -sv [file join $root rtl axi_matrix_accelerator.sv]

# ----------------------------------------
# Read existing timing constraints
# ----------------------------------------

read_xdc [file join $root constraints timing.xdc]

# ----------------------------------------
# Synthesis
# ----------------------------------------

synth_design -top axi_matrix_accelerator \
    -part $part \
    -mode out_of_context

report_utilization -file [file join $reports utilization_synth.rpt]

report_timing_summary -file [file join $reports timing_synth.rpt]

write_checkpoint -force [file join $build synthesized.dcp]

# ----------------------------------------
# Implementation
# ----------------------------------------

opt_design

place_design

phys_opt_design

route_design

# ----------------------------------------
# Generate implementation reports
# ----------------------------------------

report_utilization -file [file join $reports utilization_impl.rpt]

report_timing_summary -file [file join $reports timing_impl.rpt]

report_route_status -file [file join $reports route_status.rpt]

report_power -file [file join $reports power_impl.rpt]

report_drc -file [file join $reports drc_impl.rpt]

report_methodology -file [file join $reports methodology_impl.rpt]

# Save implemented hardware design
write_checkpoint -force [file join $build implemented.dcp]

puts "===================================="
puts "AXI FPGA IMPLEMENTATION COMPLETED"
puts "Reports saved to: $reports"
puts "===================================="
