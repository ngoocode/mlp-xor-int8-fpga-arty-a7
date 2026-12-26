# ==============================================================================
# Program Arty A7-35T FPGA Bitstream & Run MicroBlaze ELF via XSCT JTAG
# Usage: xsct.bat program_board.tcl
# ==============================================================================

set root_dir "C:/HeThongNhung/project_cuoi"
set bit_path "$root_dir/vivado_proj/mlp_xor_soc/mlp_xor_soc.runs/impl_1/system_wrapper.bit"
set elf_path "$root_dir/vitis_ws/mlp_xor_app/Debug/mlp_xor_app.elf"

if {![file exists $bit_path]} {
    error "Bitstream not found: $bit_path"
}
if {![file exists $elf_path]} {
    error "ELF not found: $elf_path"
}

connect
puts "=== JTAG Targets ==="
puts [targets]

# Program FPGA fabric
targets -set -filter {name =~ "xc7a35t*"}
fpga -file $bit_path
after 500

# Download & run MicroBlaze ELF
targets -set -filter {name =~ "MicroBlaze #0*"}
rst -processor
dow $elf_path
con

puts "SUCCESS: Arty A7-35T programmed and mlp_xor_app running!"
puts "Open Serial Terminal (115200 baud, 8N1) on the Arty USB-UART COM port."
