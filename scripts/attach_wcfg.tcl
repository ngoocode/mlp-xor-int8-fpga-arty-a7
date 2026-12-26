# ==============================================================================
# Attach clean waveform configuration (.wcfg) to existing mlp_xor_sim project
# ==============================================================================
set root_dir "C:/HeThongNhung/project_cuoi"
set xpr_path "$root_dir/sim_proj/mlp_xor_sim.xpr"
set wcfg_src "$root_dir/ip_repo/mlp_xor_ip/tb/tb_mlp_xor_ip_behav.wcfg"

open_project $xpr_path
add_files -fileset sim_1 -norecurse $wcfg_src
set_property -name {xsim.view} -value $wcfg_src -objects [get_filesets sim_1]
close_project
puts "SUCCESS: Attached clean waveform config ($wcfg_src) to mlp_xor_sim.xpr"
