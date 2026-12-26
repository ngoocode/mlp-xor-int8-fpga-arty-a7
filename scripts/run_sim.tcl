# ==============================================================================
# Run RTL Simulation of mlp_xor_ip_v1_0 using Vivado xsim
# ==============================================================================
set root_dir "C:/HeThongNhung/project_cuoi"
set sim_proj "$root_dir/logs/sim_tmp_proj"

file delete -force $sim_proj
create_project sim_mlp_xor $sim_proj -part xc7a35ticsg324-1L -force

add_files -norecurse [list \
    "$root_dir/ip_repo/mlp_xor_ip/hdl/mlp_xor_core.v" \
    "$root_dir/ip_repo/mlp_xor_ip/hdl/mlp_xor_ip_v1_0.v" \
]
add_files -fileset sim_1 -norecurse [list \
    "$root_dir/ip_repo/mlp_xor_ip/tb/tb_mlp_xor_ip.v" \
    "$root_dir/python/generated/tb_vectors.vh" \
]

set_property top tb_mlp_xor_ip [get_filesets sim_1]
set_property include_dirs [list "$root_dir/python/generated"] [get_filesets sim_1]
update_compile_order -fileset sources_1
update_compile_order -fileset sim_1

launch_simulation
run all
close_sim
close_project
file delete -force $sim_proj
puts "SUCCESS: Simulation finished."
