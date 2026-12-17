#!/usr/bin/env bash
# Run Hog directives with Vivado 2022.2 from Git Bash (Windows) or Linux.
# Can be called from anywhere; it always works from this Vivado/ folder, which is
# the Hog root (it contains Hog/ and Top/; Hog creates Projects/ and bin/ here).
#
#   ./Vivado/hog.sh CREATE kr260_mcdma8                # (re)create the Vivado project
#   ./Vivado/hog.sh WORKFLOW -recreate kr260_mcdma8    # recreate + synth + impl + bitstream + XSA
#   ./Vivado/hog.sh HELP
#
# Nothing outside the repo is modified:
#   - PATH is changed only for this process (Hog spawns extra "vivado"
#     instances, e.g. to export the XSA, and they must be 2022.2).
#   - Board files come from Vivado/boards via Vivado/tcl/vivado_init.tcl.
# Xilinx install root: $XILINX_ROOT if set, else the first of /c/Xilinx,
# /d/Xilinx that has Vivado 2022.2 (e.g. XILINX_ROOT=/e/Xilinx ./Vivado/hog.sh ...).

set -euo pipefail

VIVADO_VERSION="2022.2"
if [ -z "${XILINX_ROOT:-}" ]; then
  XILINX_ROOT=/c/Xilinx
  for root in /c/Xilinx /d/Xilinx /tools/Xilinx /opt/Xilinx; do
    if [ -d "$root/Vivado/$VIVADO_VERSION/bin" ]; then
      XILINX_ROOT="$root"
      break
    fi
  done
fi
export PATH="$XILINX_ROOT/Vivado/$VIVADO_VERSION/bin:$XILINX_ROOT/Vitis/$VIVADO_VERSION/bin:$PATH"

# Hog runs from its root: this Vivado/ folder (where Hog/ and Top/ live)
cd "$(dirname "${BASH_SOURCE[0]}")"

case "$(uname -s)" in
  MINGW*|MSYS*|CYGWIN*) VIVADO=vivado.bat ;;
  *)                    VIVADO=vivado ;;
esac

exec "$VIVADO" -mode batch -notrace -nojournal -nolog \
  -source tcl/vivado_init.tcl \
  -source Hog/Tcl/launch.tcl -tclargs "$@"
