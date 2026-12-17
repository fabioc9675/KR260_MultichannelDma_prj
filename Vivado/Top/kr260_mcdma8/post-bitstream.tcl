# User post-bitstream hook, sourced by Hog/Tcl/integrated/post-bitstream.tcl
# at the end of the bitstream step (batch WORKFLOW or GUI "Generate Bitstream").
#
# Hog leaves the bitstream and the XSA in bin/<proj>-<version>/ (traceable names).
# Here they are copied to Vivado/Products/ with stable names, so Vitis' platform.tcl
# and the Linux steps always point to the same paths. Vivado/Products is versioned.
#
# Variables available from Hog: repo_path (= the Hog root, Vivado/), dst_dir, proj_name, describe

set products_dir [file normalize "$repo_path/Products"]
file mkdir $products_dir
foreach {src dst} [list \
    "$dst_dir/${proj_name}-${describe}.xsa" "$products_dir/kria_bd_wrapper.xsa" \
    "$dst_dir/${proj_name}-${describe}.bit" "$products_dir/kr260_mcdma8.bit"] {
  if {[file exists $src]} {
    file copy -force $src $dst
    Msg Info "Copied [file tail $src] to $dst"
  } else {
    Msg Warning "$src not found: [file tail $dst] not updated. \
    Check Projects/$proj_name/$proj_name.runs/impl_1/*.log"
  }
}
# Which version the stable files come from
set fp [open "$products_dir/xsa_version.txt" w]
puts $fp "${proj_name}-${describe}"
close $fp
