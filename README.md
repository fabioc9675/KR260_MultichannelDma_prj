# KR260 Multichannel DMA

Multichannel data capture on the **AMD Kria KR260** with the **AXI MCDMA**: eight ramp generators
in the programmable logic stream packets through an AXI4-Stream switch into the MCDMA (S2MM,
8 channels), which writes them to DDR. A user-space C library on PetaLinux drives the DMA through
UIO (registers and per-channel interrupts) and XRT buffers (DMA memory), without a kernel driver.

```
8 x axis_ramp ─► 8 x AXIS FIFO (packet) ─► AXIS Switch 8:1 ─► AXI MCDMA S2MM ─► HP0 ─► DDR
                                                                   │ 8 IRQ
                                                       PetaLinux: UIO + XRT ─► Linux/mcdma
```

Tools: Vivado 2022.2, [Hog](https://hog.readthedocs.io) for the Vivado project, PetaLinux 2022.2
image on the board (gcc, make, dtc, fpgautil, xmutil, XRT/zocl).

## Repository layout

| Folder | Content |
|---|---|
| `Vivado/` | Hardware. Hog root: `Hog/` (submodule), `Top/kr260_mcdma8/` (project definition), `hog.sh` |
| `Vivado/src/`, `Vivado/sim/` | `axis_ramp.vhd` and its self-checking testbench |
| `Vivado/BD/kria_bd/` | Block design (`.bd`) and its VHDL wrapper |
| `Vivado/scripts/` | Tcl that rebuilds the block design from scratch (base design + MCDMA capture) |
| `Vivado/constraints/` | Fan and user LED pins of the KR260 |
| `Vivado/Products/` | Bitstream and XSA of the last build (versioned) |
| `Linux/overlay/` | Device tree overlay, `shell.json` and `uio_bind.sh` for the board |
| `Linux/mcdma/` | C library and test programs (driver / platform / app, plus a PC model) |
| `docs/` | Step-by-step tutorial |

## Quick start

Clone with the submodule:

```bash
git clone --recursive https://github.com/fabioc9675/KR260_MultichannelDma_prj.git
```

Build the hardware (Git Bash on Windows, or Linux):

```bash
./Vivado/hog.sh WORKFLOW -recreate kr260_mcdma8     # bitstream + XSA -> Vivado/Products/
```

Then follow the tutorial in `docs/` to generate the overlay, load it on the KR260 and run the
capture programs in `Linux/mcdma/`.
