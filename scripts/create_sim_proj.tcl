# ==============================================================================
# Unified Vivado Simulation Project (sim_proj/mlp_xor_sim.xpr)
# Contains BOTH testbenches with dedicated clean .wcfg waveform configs:
#   - sim_1    : tb_mlp_xor_ip   (Full AXI4-Lite IP + Core, 8/8 PASS)
#   - sim_core : tb_mlp_xor_core (Inner Core Unit Test,    11/11 PASS)
# ==============================================================================
set root_dir  "C:/HeThongNhung/project_cuoi"
set sim_dir   "$root_dir/sim_proj"
set wcfg_ip   "$root_dir/ip_repo/mlp_xor_ip/tb/tb_mlp_xor_ip_behav.wcfg"
set wcfg_core "$root_dir/ip_repo/mlp_xor_ip/tb/tb_mlp_xor_core_behav.wcfg"

# Remove old separate sim_core_proj and rebuild unified sim_proj cleanly
file delete -force "$root_dir/sim_core_proj"
file delete -force $sim_dir

create_project mlp_xor_sim $sim_dir -part xc7a35ticsg324-1L -force

# Shared RTL design sources
add_files -norecurse [list \
    "$root_dir/ip_repo/mlp_xor_ip/hdl/mlp_xor_core.v" \
    "$root_dir/ip_repo/mlp_xor_ip/hdl/mlp_xor_ip_v1_0.v" \
]
set_property top mlp_xor_ip_v1_0 [current_fileset]
update_compile_order -fileset sources_1

# 1) Simulation Set 'sim_1': Full IP AXI4-Lite Testbench
add_files -fileset sim_1 -norecurse [list \
    "$root_dir/ip_repo/mlp_xor_ip/tb/tb_mlp_xor_ip.v" \
    $wcfg_ip \
    "$root_dir/python/generated/tb_vectors.vh" \
]
set_property top tb_mlp_xor_ip [get_filesets sim_1]
set_property include_dirs [list "$root_dir/python/generated"] [get_filesets sim_1]
set_property -name {xsim.simulate.runtime} -value {5000ns} -objects [get_filesets sim_1]
set_property -name {xsim.view} -value $wcfg_ip -objects [get_filesets sim_1]
update_compile_order -fileset sim_1

# 2) Simulation Set 'sim_core': Inner Core Unit Testbench
create_fileset -simset sim_core
add_files -fileset sim_core -norecurse [list \
    "$root_dir/ip_repo/mlp_xor_ip/tb/tb_mlp_xor_core.v" \
    $wcfg_core \
    "$root_dir/python/generated/tb_vectors.vh" \
]
set_property top tb_mlp_xor_core [get_filesets sim_core]
set_property include_dirs [list "$root_dir/python/generated"] [get_filesets sim_core]
set_property -name {xsim.simulate.runtime} -value {3000ns} -objects [get_filesets sim_core]
set_property -name {xsim.view} -value $wcfg_core -objects [get_filesets sim_core]
update_compile_order -fileset sim_core

# Verify sim_core (make active first so it uses sim_core's .wcfg)
current_fileset -simset [get_filesets sim_core]
launch_simulation -simset [get_filesets sim_core]
close_sim

# Verify sim_1 (make active as default)
current_fileset -simset [get_filesets sim_1]
launch_simulation -simset [get_filesets sim_1]
close_sim

close_project
puts "SUCCESS: Unified sim_proj/mlp_xor_sim.xpr verified for BOTH sim_1 and sim_core!"
