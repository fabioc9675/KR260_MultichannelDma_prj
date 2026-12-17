# User post-creation hook, sourced by Hog after creating the project and adding its files.
# The KR260 carrier connection (the two SOM240 connectors). It is not in hog.conf because
# Hog sets the properties of [main] in its own order and BOARD_PART, set afterwards, clears it.
set_property board_connections {som240_1_connector xilinx.com:kr260_carrier:som240_1_connector:1.0 som240_2_connector xilinx.com:kr260_carrier:som240_2_connector:1.0} [current_project]
Msg Info "KR260 carrier connection: [get_property board_connections [current_project]]"

# Settings > General > "Project is an extensible Vitis platform" (DSAExtensible in the .xpr).
# Not in hog.conf: Hog's check reports platform.extensible as "not a valid Vivado property".
set_property platform.extensible true [current_project]
Msg Info "Extensible Vitis platform: [get_property platform.extensible [current_project]]"

# Automatic compile order. Hog creates the project in this mode, but setting the top module
# leaves it in manual (DisplayOnly), and in manual mode Vivado ignores module references:
# "Add Module" and create_bd_cell -reference axis_ramp fail with "Failed to resolve reference".
set_property source_mgmt_mode All [current_project]
update_compile_order -fileset sources_1
Msg Info "Compile order: [get_property source_mgmt_mode [current_project]]"
