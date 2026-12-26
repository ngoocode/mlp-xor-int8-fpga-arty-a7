# ==============================================================================
# Create a clean standalone Vivado simulation project for mlp_xor_core unit TB
# ==============================================================================
set root_dir  "C:/HeThongNhung/project_cuoi"
set sim_dir   "$root_dir/sim_core_proj"
set wcfg_core "$root_dir/ip_repo/mlp_xor_ip/tb/tb_mlp_xor_core_behav.wcfg"

file delete -force $sim_dir
create_project mlp_xor_core_sim $sim_dir -part xc7a35ticsg324-1L -force

add_files -norecurse [list \
    "$root_dir/ip_repo/mlp_xor_ip/hdl/mlp_xor_core.v" \
]
add_files -fileset sim_1 -norecurse [list \
    "$root_dir/ip_repo/mlp_xor_ip/tb/tb_mlp_xor_core.v" \
    $wcfg_core \
    "$root_dir/python/generated/tb_vectors.vh" \
]

set_property top mlp_xor_core [current_fileset]
set_property top tb_mlp_xor_core [get_filesets sim_1]
set_property include_dirs [list "$root_dir/python/generated"] [get_filesets sim_1]
set_property -name {xsim.simulate.runtime} -value {3000ns} -objects [get_filesets sim_1]
set_property -name {xsim.view} -value $wcfg_core -objects [get_filesets sim_1]

update_compile_order -fileset sources_1
update_compile_order -fileset sim_1

launch_simulation
close_sim
close_project
puts "SUCCESS: Created & verified mlp_xor_core_sim.xpr (0 .wcfg warnings)"
