# ==============================================================================
# Vitis 2022.2 XSCT Application Builder for Arty A7-35T (mlp_xor_ip)
# ==============================================================================

set root_dir  "C:/HeThongNhung/project_cuoi"
set ws_dir    "$root_dir/vitis_ws"
set xsa_path  "$root_dir/system_wrapper.xsa"
set src_dir   "$root_dir/vitis_src"
set plat_name "arty35t_mlp_plat"
set app_name  "mlp_xor_app"

file delete -force $ws_dir
file mkdir $ws_dir
setws $ws_dir

# 1. Create and build Hardware Platform
platform create -name $plat_name -hw $xsa_path -proc microblaze_0 -os standalone -out $ws_dir
platform active $plat_name
platform generate

# 2. Create Empty Application (C)
app create -name $app_name -platform $plat_name -domain standalone_domain -template {Empty Application(C)}

# 3. Copy all C/H sources from vitis_src
foreach f [glob -nocomplain "$src_dir/*.c" "$src_dir/*.h"] {
    file copy -force $f "$ws_dir/$app_name/src/[file tail $f]"
    puts "Copied: [file tail $f]"
}

# 4. Build Debug ELF
app config -name $app_name build-config debug
app config -name $app_name -set compiler-optimization {Optimize more (-O2)}
app build -name $app_name

set elf_path "$ws_dir/$app_name/Debug/$app_name.elf"
if {[file exists $elf_path]} {
    puts "SUCCESS: Built ELF at $elf_path"
} else {
    error "Build finished but ELF not found at $elf_path"
}
