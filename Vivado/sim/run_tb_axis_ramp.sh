#!/usr/bin/env bash
# Simulate src/axis_ramp.vhd with its self-checking testbench (xsim, Vivado 2022.2).
# Git Bash (Windows) or Linux, from anywhere:
#
#   ./Vivado/sim/run_tb_axis_ramp.sh
#
# PATH is changed only for this process. Outputs go to sim/work/ (ignored by git).
# Xilinx root: $XILINX_ROOT, else the first of /c/Xilinx, /d/Xilinx with Vivado 2022.2.
set -euo pipefail

if [ -z "${XILINX_ROOT:-}" ]; then
  XILINX_ROOT=/c/Xilinx
  for root in /c/Xilinx /d/Xilinx /tools/Xilinx /opt/Xilinx; do
    [ -d "$root/Vivado/2022.2/bin" ] && { XILINX_ROOT="$root"; break; }
  done
fi
export PATH="$XILINX_ROOT/Vivado/2022.2/bin:$PATH"

case "$(uname -s)" in
  MINGW*|MSYS*|CYGWIN*) X=.bat ;;
  *)                    X=   ;;
esac

cd "$(dirname "${BASH_SOURCE[0]}")"
mkdir -p work
cd work

xvhdl$X ../../src/axis_ramp.vhd        > compile.txt
xvhdl$X --2008 ../tb_axis_ramp.vhd     >> compile.txt
xelab$X -debug off tb_axis_ramp -s tb_axis_ramp >> compile.txt
xsim$X tb_axis_ramp -R > sim.txt

grep -E "OK |FAIL|ERROR|TEST " sim.txt
grep -q "TEST PASSED" sim.txt
