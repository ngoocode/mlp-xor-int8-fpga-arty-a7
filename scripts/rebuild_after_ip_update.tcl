# ==============================================================================
# Incremental Rebuild after Updating mlp_xor_ip (reuses MicroBlaze/UART/GPIO OOC cache)
# ==============================================================================
set root_dir  "C:/HeThongNhung/project_cuoi"
set proj_xpr  "$root_dir/vivado_proj/mlp_xor_soc/mlp_xor_soc.xpr"

open_project $proj_xpr
update_ip_catalog -rebuild
open_bd_design [get_files system.bd]

set locked_ips [get_ips -quiet -filter {IS_LOCKED == 1}]
if {[llength $locked_ips] > 0} {
    upgrade_ip $locked_ips
}
generate_target all [get_files system.bd]
validate_bd_design
save_bd_design

# Reset any existing OOC run for mlp_xor_ip if present, plus top synth_1
set ip_runs [get_runs -quiet *mlp_xor_ip*synth*]
if {[llength $ip_runs] > 0} {
    reset_run $ip_runs
}
reset_run synth_1

launch_runs impl_1 -to_step write_bitstream -jobs 4
wait_on_run impl_1

set impl_status [get_property STATUS [get_runs impl_1]]
puts "Implementation status: $impl_status"
if {![string match "*Complete*" $impl_status]} {
    error "Bitstream generation failed: $impl_status"
}

open_run impl_1
report_utilization -file "$root_dir/logs/utilization_report.txt"
report_utilization -hierarchical -file "$root_dir/logs/utilization_hierarchical.txt"
report_timing_summary -file "$root_dir/logs/timing_summary.txt"

write_hw_platform -fixed -include_bit -force -file "$root_dir/system_wrapper.xsa"
puts "SUCCESS: Updated bitstream & XSA at $root_dir/system_wrapper.xsa"
close_project
