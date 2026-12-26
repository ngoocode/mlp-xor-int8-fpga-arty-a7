# ==============================================================================
# Vivado IP Packager script for mlp_xor_ip (AXI4-Lite Slave)
# Usage: vivado -mode batch -source package_ip.tcl
# ==============================================================================

set root_dir "C:/HeThongNhung/project_cuoi"
set ip_dir   "$root_dir/ip_repo/mlp_xor_ip"
set pkg_proj "$root_dir/logs/pkg_tmp_proj"

file delete -force $pkg_proj
create_project pkg_mlp_xor $pkg_proj -part xc7a35ticsg324-1L -force

add_files -norecurse [list \
    "$ip_dir/hdl/mlp_xor_core.v" \
    "$ip_dir/hdl/mlp_xor_ip_v1_0.v" \
]
set_property top mlp_xor_ip_v1_0 [current_fileset]
update_compile_order -fileset sources_1

# Package IP in-place into ip_repo/mlp_xor_ip
ipx::package_project -root_dir $ip_dir -vendor user.org -library user -taxonomy /UserIP -import_files -force

set core [ipx::current_core]
set_property name         mlp_xor_ip $core
set_property display_name {MLP XOR INT8 Accelerator IP (2-4-1)} $core
set_property description  {AXI4-Lite INT8 MLP 2-4-1 inference accelerator for XOR with software-loaded weights} $core
set_property version      1.0 $core
set_property core_revision 2 $core

# Ensure AXI4-Lite bus interface, clock, reset, and address map are properly associated
ipx::infer_bus_interface s_axi_aclk    xilinx.com:signal:clock_rtl:1.0 $core
ipx::infer_bus_interface s_axi_aresetn xilinx.com:signal:reset_rtl:1.0 $core
ipx::associate_bus_interfaces -busif s_axi -clock s_axi_aclk -reset s_axi_aresetn $core

# Verify memory map range (4KB minimum for AXI4-Lite)
ipx::create_xgui_files $core
ipx::update_checksums $core
ipx::check_integrity $core
ipx::save_core $core

close_project
file delete -force $pkg_proj

puts "SUCCESS: Packaged mlp_xor_ip at $ip_dir"
