
set root [file normalize [file join [file dirname [info script]] ..]]

set part xc7a200tfbg676-2

set reports [file join $root benchmarks fpga]
set build [file join $root build vivado]

file mkdir $reports
file mkdir $build

read_verilog -sv [file join $root rtl processing_element.sv]
read_verilog -sv [file join $root rtl systolic_array.sv]
read_verilog -sv [file join $root rtl matrix_accelerator.sv]

read_xdc [file join $root constraints timing.xdc]

synth_design -top matrix_accelerator \
    -part $part \
    -mode out_of_context

report_utilization -file [file join $reports utilization_synth.rpt]
report_timing_summary -file [file join $reports timing_synth.rpt]

write_checkpoint -force [file join $build synthesized.dcp]

opt_design
place_design
phys_opt_design
route_design

report_utilization -file [file join $reports utilization_impl.rpt]
report_timing_summary -file [file join $reports timing_impl.rpt]
report_route_status -file [file join $reports route_status.rpt]
report_power -file [file join $reports power_impl.rpt]
report_drc -file [file join $reports drc_impl.rpt]
report_methodology -file [file join $reports methodology_impl.rpt]

write_checkpoint -force [file join $build implemented.dcp]

puts "===================================="
puts "FPGA IMPLEMENTATION COMPLETED"
puts "Reports saved to: $reports"
puts "===================================="
