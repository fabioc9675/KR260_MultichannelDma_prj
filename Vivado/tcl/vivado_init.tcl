# Repo-local Vivado init script, loaded with "-source" by Vivado/hog.sh before Hog.
# Only affects that Vivado process: nothing is written to the user profile
# or the Xilinx installation.
#
# Registers the board files versioned in <repo>/Vivado/boards, so that
# batch Vivado can resolve BOARD_PART without the Vivado Store.

set repo_boards [file normalize [file join [file dirname [info script]] .. boards]]
if {[file isdirectory $repo_boards]} {
  set_param board.repoPaths [list $repo_boards]
  puts "INFO: \[vivado_init\] board.repoPaths set to $repo_boards"
}
