# ============================================================================
# Vivado Non-Project Mode Reproducible Build & PPA Extraction Script
# Usage: vivado -mode batch -source scripts/vivado/build_bitstream.tcl \
#               -tclargs <synth|impl|bit> <part> <build_dir>
# ============================================================================

set stage     [lindex $argv 0]
set part      [lindex $argv 1]
set build_dir [lindex $argv 2]

if {$stage eq ""}     { set stage "bit" }
if {$part eq ""}      { set part "xc7a35tfgg484-2" }
if {$build_dir eq ""} { set build_dir "build" }

file mkdir $build_dir
file mkdir "$build_dir/reports"

puts "INFO: Building ArtixVision-ISP-Flow (stage=$stage, part=$part)"

# 1. Read SystemVerilog RTL Sources
read_verilog -sv [list \
    rtl/pkg/artixvision_pkg.sv \
    rtl/common/sync_2ff.sv \
    rtl/common/async_fifo.sv \
    rtl/common/skid_buffer.sv \
    rtl/common/axi_lite_regfile.sv \
    rtl/axi_arbiter/axi4_qos_arbiter.sv \
    rtl/axi_arbiter/triple_buf_ctrl.sv \
    rtl/isp/isp_line_buffer.sv \
    rtl/isp/isp_demosaic_bayer.sv \
    rtl/isp/isp_awb_ae_gamma.sv \
    rtl/isp/isp_gauss3x3.sv \
    rtl/isp/isp_pipeline_top.sv \
    rtl/cv_flow/lk_optical_flow_core.sv \
    rtl/eth_udp/rgmii_udp_stack.sv \
    rtl/eth_udp/udp_to_axilite_bridge.sv \
    rtl/hdmi/hdmi_osd_overlay.sv \
    rtl/top/artixvision_top.sv \
]

# 2. Read Timing & Physical Constraints
read_xdc constraints/davinci_xc7a35t_timing.xdc

# 3. Synthesis
synth_design -top artixvision_top -part $part -flatten_hierarchy rebuilt \
    -directive AreaOptimized_high
write_checkpoint -force "$build_dir/post_synth.dcp"
report_utilization -file "$build_dir/reports/post_synth_util.rpt"
report_timing_summary -file "$build_dir/reports/post_synth_timing.rpt"

if {$stage eq "synth"} {
    puts "INFO: Synthesis stage completed."
    exit 0
}

# 4. Implementation (Opt -> Place -> PhysOpt -> Route)
opt_design -directive Explore
place_design -directive ExtraNetDelay_high
phys_opt_design -directive AggressiveExplore
route_design -directive AggressiveExplore

write_checkpoint -force "$build_dir/post_route.dcp"
report_utilization -hierarchical -file "$build_dir/reports/post_route_util.rpt"
report_timing_summary -delay_type min_max -report_unconstrained \
    -check_timing_verbose -max_paths 10 -file "$build_dir/reports/post_route_timing.rpt"
report_cdc -details -file "$build_dir/reports/post_route_cdc.rpt"
report_power -file "$build_dir/reports/post_route_power.rpt"

# Enforce WNS >= 0.000 ns timing closure gate
set wns [get_property SLACK [get_timing_paths -max_paths 1 -nworst 1 -setup]]
puts "INFO: Post-Route Setup WNS = $wns ns"
if {$wns < 0.0} {
    puts "ERROR: Timing closure failed! WNS = $wns ns (< 0.0 ns)."
    exit 1
}

if {$stage eq "impl"} {
    puts "INFO: Implementation stage completed with WNS >= 0."
    exit 0
}

# 5. Bitstream Generation
write_bitstream -force "$build_dir/artixvision_top.bit"
puts "INFO: Bitstream generated at $build_dir/artixvision_top.bit"
exit 0
