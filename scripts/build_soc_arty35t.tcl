# ==============================================================================
# Build Arty A7-35T SoC with MicroBlaze + mlp_xor_ip (AXI4-Lite) + UART + GPIO + Timer
# Target: Digilent Arty A7-35T (xc7a35ticsg324-1L) on Vivado 2022.2
# ==============================================================================

set root_dir  "C:/HeThongNhung/project_cuoi"
set proj_name "mlp_xor_soc"
set proj_dir  "$root_dir/vivado_proj"
set ip_repo   "$root_dir/ip_repo"

puts "=== Building Arty A7-35T SoC: $proj_name ==="

# Locate Arty A7-35 board part
set board_candidates [get_board_parts -quiet *arty-a7-35*]
if {[llength $board_candidates] == 0} {
    error "Digilent Arty A7-35 board files not found in Vivado!"
}
set board_part [lindex $board_candidates end]
puts "Using board_part: $board_part"

# 1. Create Vivado project
file delete -force "$proj_dir/$proj_name"
create_project $proj_name "$proj_dir/$proj_name" -part xc7a35ticsg324-1L -force
set_property board_part $board_part [current_project]

# Add local custom IP repository
set_property ip_repo_paths [list $ip_repo] [current_project]
update_ip_catalog -rebuild

# Verify mlp_xor_ip is visible
if {[llength [get_ipdefs -quiet user.org:user:mlp_xor_ip:1.0]] == 0} {
    error "Custom IP user.org:user:mlp_xor_ip:1.0 not found in $ip_repo!"
}

# 2. Create Block Design 'system'
create_bd_design "system"

# 3. Clocking Wizard (100 MHz single clock, active-low reset)
create_bd_cell -type ip -vlnv xilinx.com:ip:clk_wiz:6.0 clk_wiz_0
apply_board_connection -board_interface "sys_clock" -ip_intf "clk_wiz_0/clock_CLK_IN1" -diagram "system"
set_property -dict [list \
    CONFIG.CLKOUT1_REQUESTED_OUT_FREQ {100.000} \
    CONFIG.RESET_TYPE {ACTIVE_LOW} \
    CONFIG.RESET_PORT {resetn} \
] [get_bd_cells clk_wiz_0]

apply_bd_automation -rule xilinx.com:bd_rule:board -config { \
    Board_Interface {reset ( System Reset ) } \
    Manual_Source {New External Port (ACTIVE_LOW)} \
} [get_bd_pins clk_wiz_0/resetn]

# 4. MicroBlaze (64KB Local BRAM, Debug Only, Peripheral AXI enabled, 100 MHz)
create_bd_cell -type ip -vlnv xilinx.com:ip:microblaze:11.0 microblaze_0
apply_bd_automation -rule xilinx.com:bd_rule:microblaze -config { \
    axi_intc {0} \
    axi_periph {Enabled} \
    cache {None} \
    clk {/clk_wiz_0/clk_out1 (100 MHz)} \
    cores {1} \
    debug_module {Debug Only} \
    ecc {None} \
    local_mem {64KB} \
    preset {None} \
} [get_bd_cells microblaze_0]

# Ensure board reset drives proc_sys_reset ext_reset_in
set rst_cell [get_bd_cells -quiet rst_clk_wiz_0_100M]
if {$rst_cell ne ""} {
    if {[llength [get_bd_nets -quiet -of_objects [get_bd_pins $rst_cell/ext_reset_in]]] == 0} {
        connect_bd_net [get_bd_ports reset] [get_bd_pins $rst_cell/ext_reset_in]
    }
}

# 5. AXI UART Lite (usb_uart @ 115200 baud)
create_bd_cell -type ip -vlnv xilinx.com:ip:axi_uartlite:2.0 axi_uartlite_0
apply_board_connection -board_interface "usb_uart" -ip_intf "axi_uartlite_0/UART" -diagram "system"
set_property -dict [list CONFIG.C_BAUDRATE {115200}] [get_bd_cells axi_uartlite_0]
apply_bd_automation -rule xilinx.com:bd_rule:axi4 -config { \
    Clk_master {/clk_wiz_0/clk_out1 (100 MHz)} \
    Clk_slave {Auto} \
    Clk_xbar {Auto} \
    Master {/microblaze_0 (Periph)} \
    Slave {/axi_uartlite_0/S_AXI} \
    ddr_seg {Auto} \
    intc_ip {Auto} \
    master_apm {0} \
} [get_bd_intf_pins axi_uartlite_0/S_AXI]

# 6. AXI GPIO Dual-Channel (Ch1: dip_switches_4bits, Ch2: led_4bits)
create_bd_cell -type ip -vlnv xilinx.com:ip:axi_gpio:2.0 axi_gpio_0
set_property -dict [list CONFIG.C_IS_DUAL {1}] [get_bd_cells axi_gpio_0]
apply_board_connection -board_interface "dip_switches_4bits" -ip_intf "axi_gpio_0/GPIO" -diagram "system"
apply_board_connection -board_interface "led_4bits" -ip_intf "axi_gpio_0/GPIO2" -diagram "system"
apply_bd_automation -rule xilinx.com:bd_rule:axi4 -config { \
    Clk_master {/clk_wiz_0/clk_out1 (100 MHz)} \
    Clk_slave {Auto} \
    Clk_xbar {Auto} \
    Master {/microblaze_0 (Periph)} \
    Slave {/axi_gpio_0/S_AXI} \
    ddr_seg {Auto} \
    intc_ip {Auto} \
    master_apm {0} \
} [get_bd_intf_pins axi_gpio_0/S_AXI]

# 7. AXI Timer (for HW IP vs SW C cycle benchmark)
create_bd_cell -type ip -vlnv xilinx.com:ip:axi_timer:2.0 axi_timer_0
apply_bd_automation -rule xilinx.com:bd_rule:axi4 -config { \
    Clk_master {/clk_wiz_0/clk_out1 (100 MHz)} \
    Clk_slave {Auto} \
    Clk_xbar {Auto} \
    Master {/microblaze_0 (Periph)} \
    Slave {/axi_timer_0/S_AXI} \
    ddr_seg {Auto} \
    intc_ip {Auto} \
    master_apm {0} \
} [get_bd_intf_pins axi_timer_0/S_AXI]

# 8. Custom IP: mlp_xor_ip (AXI4-Lite Slave)
create_bd_cell -type ip -vlnv user.org:user:mlp_xor_ip:1.0 mlp_xor_ip_0
apply_bd_automation -rule xilinx.com:bd_rule:axi4 -config { \
    Clk_master {/clk_wiz_0/clk_out1 (100 MHz)} \
    Clk_slave {Auto} \
    Clk_xbar {Auto} \
    Master {/microblaze_0 (Periph)} \
    Slave {/mlp_xor_ip_0/s_axi} \
    ddr_seg {Auto} \
    intc_ip {Auto} \
    master_apm {0} \
} [get_bd_intf_pins mlp_xor_ip_0/s_axi]

# Validate & Save Block Design
regenerate_bd_layout
validate_bd_design
save_bd_design

# Print assigned address map
puts "=== Assigned Address Segments ==="
foreach seg [get_bd_addr_segs -of_objects [get_bd_addr_spaces microblaze_0/Data]] {
    puts "  $seg : Offset=[get_property OFFSET $seg] Range=[get_property RANGE $seg]"
}

# Create HDL Wrapper
set bd_file [get_files system.bd]
make_wrapper -files $bd_file -top
set wrapper_path "$proj_dir/$proj_name/$proj_name.gen/sources_1/bd/system/hdl/system_wrapper.v"
add_files -norecurse $wrapper_path
set_property top system_wrapper [current_fileset]
update_compile_order -fileset sources_1

# Run Synthesis, Implementation & Bitstream
launch_runs impl_1 -to_step write_bitstream -jobs 4
wait_on_run impl_1
set impl_status [get_property STATUS [get_runs impl_1]]
puts "Implementation status: $impl_status"
if {![string match "*Complete*" $impl_status]} {
    error "Bitstream generation failed: $impl_status"
}

# Generate Utilization & Timing Reports for thesis/report documentation
open_run impl_1
report_utilization -file "$root_dir/logs/utilization_report.txt"
report_utilization -hierarchical -file "$root_dir/logs/utilization_hierarchical.txt"
report_timing_summary -file "$root_dir/logs/timing_summary.txt"

# Export Hardware Platform (XSA with bitstream)
write_hw_platform -fixed -include_bit -force -file "$root_dir/system_wrapper.xsa"
puts "SUCCESS: Exported XSA to $root_dir/system_wrapper.xsa"

close_project
