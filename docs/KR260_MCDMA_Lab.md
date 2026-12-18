# Lab: Multichannel Data Capture on the KR260 with the AXI MCDMA

Eight data sources in the programmable logic, one DMA engine, eight independent buffers in DDR,
and a C program in Linux user space that keeps them all flowing, without writing a kernel driver.

<!-- SCREENSHOT 01: photo of the KR260 on the bench (power, Ethernet, USB-UART connected). -->

![KR260 setup](images/01_kr260_setup.png)

---

## Before Starting

### What you need

| Item     | Details                                                                                                                                                                                                                                                                                                                                                                             |
| -------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Board    | **AMD Kria KR260** Robotics Starter Kit, power supply, Ethernet cable (USB-UART at 115200 is optional)                                                                                                                                                                                                                                                                        |
| SD card  | **PetaLinux 2022.2** image for the K26/KR260 (`Kria_Petalinux_OS`, or the `xilinx-kr260-starterkit` image). It must have `fpgautil`, `xmutil`, `gcc`, `make`, `dtc`, **XRT** with the `zocl` driver, the `uio_pdrv_genirq` driver and a large CMA (`cma=900M`). You do **not** need to rebuild PetaLinux: **step 11 checks your image** |
| PC       | Windows with **Vivado 2022.2** and **Git for Windows** (Git Bash)                                                                                                                                                                                                                                                                                                       |
| Accounts | User `petalinux` on the board, with its `sudo` password                                                                                                                                                                                                                                                                                                                         |

The KR260 board files (`kr260_som`, `kr260_carrier`) come with Vivado 2022.2. Check them in
**Git Bash** (use `/d/Xilinx` if you installed Xilinx in `D:`):

```bash
ls /c/Xilinx/Vivado/2022.2/data/xhub/boards/XilinxBoardStore/boards/Xilinx | grep kr260
```

Expected output:

```
kr260_carrier
kr260_som
```

> **Note**
> Every command on the PC in this lab runs in **Git Bash**, from the root of the repository,
> unless the step says otherwise. Commands on the board run in its shell (`ssh` or UART).

### Get the repository

The Vivado project is managed with **Hog** (*HDL on git*), which is a git submodule. Clone with
the submodules and work on the `devFabian` branch:

```bash
git clone --recurse-submodules https://github.com/fabioc9675/KR260_MultichannelDma_prj.git
cd KR260_MultichannelDma_prj
git checkout devFabian
git submodule update --init
ls Vivado/Hog/Tcl/launch.tcl
```

The last command must print the path of `launch.tcl`. The repository is organised like this:

| Folder                           | Content                                                                                                 |
| -------------------------------- | ------------------------------------------------------------------------------------------------------- |
| `Vivado/`                      | The hardware. Root of Hog: `Hog/` (submodule), `Top/kr260_mcdma8/` (project definition), `hog.sh` |
| `Vivado/src/`, `Vivado/sim/` | The ramp generator `axis_ramp.vhd` and its self-checking testbench                                    |
| `Vivado/BD/kria_bd/`           | The block design (`.bd`) and its VHDL wrapper                                                         |
| `Vivado/scripts/`              | `kria_bd.tcl` (Kria base design) and `kr260_mcdma8_add.tcl` (the capture system)                    |
| `Vivado/constraints/`          | Fan and user-LED pins of the KR260                                                                      |
| `Vivado/Products/`             | Bitstream and XSA of the last build                                                                     |
| `Linux/overlay/`               | Device tree overlay, `shell.json` and `uio_bind.sh`                                                 |
| `Linux/mcdma/`                 | The C library and the test programs                                                                     |

### Choose your path

The hardware can be built in two ways. Both give the same bitstream.

| Path                             | What you do                                                                                                                                             | Time                | Go to                                                        |
| -------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------- | ------------------------------------------------------------ |
| **A. Short (by command)**  | One command recreates the Vivado project from the repository and builds the bitstream. You read the design description but do not draw the block design | ~25 min, unattended | [Hardware, path A](#path-a-build-by-command)                  |
| **B. Manual (in the GUI)** | You create the block design yourself, block by block, check it, and build the bitstream                                                                 | 2–3 h              | [Hardware, path B](#path-b-build-the-block-design-in-the-gui) |

If this is your first time with the AXI MCDMA, choose **B**: building the block design is the
best way to understand the system. Choose **A** if you already know the design, or if you only
need the bitstream to work on the software.

> **Note**
> If `Vivado/Products/` already contains `kr260_mcdma8.bit`, you can also skip the hardware
> completely and go to [Software](#software).

---

## Laboratory outline

### Introduction

A data acquisition system usually has several sources (ADCs, detectors, sensors) that produce
samples continuously. The processor must not copy every sample: a **DMA** engine writes them to
memory and the processor only looks at the result. When there are many sources, the **AXI
MCDMA** (*Multichannel DMA*) handles up to 16 channels with a single IP core, each channel with
its own buffers and its own interrupt.

In this lab, eight **ramp generators** in the programmable logic (PL) play the role of eight
ADCs. Each one produces samples at a fixed rate and groups them in packets. Because the value is
a ramp (0, 1, 2, …), the software can check in DDR that no sample was lost, duplicated or
corrupted.

On the Linux side there is **no kernel driver for the DMA**. A C program in user space programs
the MCDMA registers, prepares its descriptors and buffers in DDR, and waits for its interrupts,
using three standard Linux mechanisms: a **device tree overlay**, **UIO** and **XRT**.

#### AXI4-Stream

The data bus between the PL blocks. There are no addresses, only a flow of words:

| Signal                      | Meaning                                                                                                                     |
| --------------------------- | --------------------------------------------------------------------------------------------------------------------------- |
| `TDATA` (32 bits)         | The data word                                                                                                               |
| `TVALID` / `TREADY`     | A word is transferred in the cycle where **both** are 1. The receiver can stop the sender by setting `TREADY` to 0  |
| `TLAST`                   | Marks the last word of a **packet**                                                                                   |
| `TDEST` (4 bits)          | Destination of the packet: the MCDMA uses it to select the **channel** (`TDEST` 0 → channel 1, …, 7 → channel 8) |
| `TID` (8), `TUSER` (16) | Free tags. The MCDMA stores them with the packet (*sideband*)                                                             |

#### The ramp generator (`Vivado/src/axis_ramp.vhd`)

One VHDL block per channel, with two generics: `CHANNEL` (1..8) and `PKT_WORDS` (512).

- Input `ctrl` (32 bits, from an AXI GPIO): bit `CHANNEL − 1` is the **enable** of that ramp;
  bits `[31:16]` are the **period** P in cycles of 100 MHz (P = 100 → one sample per µs).
- Every P cycles it produces one sample: `TDATA` has the **channel in `[31:28]`** and the
  **sample number in `[27:0]`**, which keeps counting from one packet to the next. Packets are
  512 words (2 KB).
- `TUSER` = packet number, `TDEST` = channel − 1, `TID` = channel.
- Like a real ADC, it **does not wait**. If the output is busy when a sample is due, the sample
  is lost and the 8-bit **`overflow`** counter goes up by one (it saturates at 255). In memory
  this shows as a jump in the ramp.

#### The AXI MCDMA in S2MM mode with scatter-gather

**S2MM** (*stream to memory-mapped*) is the direction from the stream to DDR (the other
direction, MM2S, is not used here). The MCDMA has no fixed destination address: each channel
follows a **list of descriptors** in DDR prepared by the software. Each descriptor (64 bytes,
64-byte aligned) says where to write **one packet**:

| Offset            | Field                                                                                                       | Written by |
| ----------------- | ----------------------------------------------------------------------------------------------------------- | ---------- |
| `0x00`/`0x04` | `NXTDESC`: **physical** address of the next descriptor (64 bits)                                    | software   |
| `0x08`/`0x0C` | `BUFFER_ADDRESS`: **physical** address of the buffer (64 bits)                                      | software   |
| `0x14`          | `CONTROL`: buffer size in bytes                                                                           | software   |
| `0x18`          | `STATUS`: bit 31 `Cmplt`, bits 30..28 errors, bit 27 `SOF`, bit 26 `EOF`, `[22:0]` bytes received | DMA        |
| `0x1C`          | Sideband: `TID` `[31:24]`, `TDEST` `[19:16]`, `TUSER` `[15:0]`                                  | DMA        |

A complete 2 KB packet leaves `STATUS = 0x8C000800` (`Cmplt` + `SOF` + `EOF` + 0x800 bytes).

The descriptors of a channel form a **ring** (the last one points to the first). Two channel
registers control it:

- **`CURDESC`**: where the DMA starts. Written once, before starting.
- **`TAILDESC`**: how far the DMA may go. Writing it **starts or resumes** the channel. When the
  DMA completes the tail descriptor, the channel goes idle.

In continuous mode the software waits for descriptors with `Cmplt`, checks the packet, **clears
its `STATUS`** and **moves `TAILDESC`** to it, so the DMA always has free descriptors ahead. If a
channel runs out of descriptors, the MCDMA **drops** the packets for that channel (it does not
stop the stream) and counts them.

With **interrupt coalescing** N, a channel interrupts **once every N packets** instead of once per
packet: fewer interrupts, less CPU.

#### Linux without a DMA driver

- A **device tree overlay** (`.dtbo`) tells the kernel what is in the PL and which bitstream to
  load. The **FPGA Manager** (`xmutil` or `fpgautil`) applies it together with the bitstream.
- **UIO** (*Userspace I/O*): each `generic-uio` node of the overlay becomes a `/dev/uioN`.
  `mmap()` gives the **registers**, `read()` **waits for the interrupt** and `write()` of a 1
  re-enables it.
- **XRT** (driver `zocl`) gives **physically contiguous**, **uncached** memory from the CMA,
  together with its **physical address**, which is the one written in the descriptors.

> **IMPORTANT**
> The kernel has a driver for the MCDMA (`xilinx_dma`), but it is meant for other kernel drivers,
> not for user programs. The overlay of this lab deliberately does **not** describe the MCDMA
> with its `compatible` string, so that driver never touches it.

### Objectives

By the end of this lab you will be able to:

- Simulate an AXI4-Stream source with a self-checking VHDL testbench.
- Create a Vivado project for the KR260 with Hog and keep only text files in git.
- Build a block design on top of the Kria base design with an AXI MCDMA, an AXI4-Stream switch and
  packet FIFOs, and verify its configuration with Tcl.
- Prepare a bitstream and a device tree overlay, and load them on the KR260 with `xmutil`.
- Drive the MCDMA from a C program in user space with UIO and XRT.
- Measure the effect of interrupt coalescing on CPU load, and find the bandwidth limit of the
  S2MM channel.

### Design description

![1797484572680](images/02_BlockDesign.png)

<!-- SCREENSHOT 02: the complete block design in Vivado (Regenerate Layout), whole canvas visible. -->

```
 PL (clk_wiz_0/clk_out1 = 100 MHz, proc_sys_reset_1)
 ┌──────────────┐   ┌───────────────┐
 │ axis_ramp_0  │──▶│ FIFO 2048 pkt │──┐
 │  CHANNEL = 1 │   └───────────────┘  │   ┌──────────────┐   ┌──────────────────┐   ┌──────────┐
 │     ...      │         ...          ├──▶│ AXIS Switch  │──▶│ AXI MCDMA S2MM   │──▶│ axi_mem_ │──▶ S_AXI_HP0_FPD ──▶ DDR
 │ axis_ramp_7  │──▶│ FIFO 2048 pkt │──┘   │ 8:1, TDEST   │   │ 8 channels, 64 b │   │ intercon │
 │  CHANNEL = 8 │   └───────────────┘      │ arb. on TLAST│   │ SG + S2MM        │   └──────────┘
 └──────▲───────┘                          └──────────────┘   └───┬──────────────┘
        │ ctrl [7:0] enables, [31:16] period                     │ s2mm_ch1..8_introut
 ┌──────┴──────┐  ┌──────────┐                                   ▼
 │ ramp_gpio   │  │ ovf_gpio │  ◀── overflow counters            concat ──▶ pl_ps_irq1[7:0]
 └──────▲──────┘  └────▲─────┘
        └──── ps8_0_axi_periph (M_AXI_HPM0_LPD, from the base design) ──── also: MCDMA S_AXI_LITE
```

- **Ramps**: 8 instances, `CHANNEL` = 1..8, all sharing the same `ctrl` word.
- **FIFOs in packet mode** (2048 words): the switch only sees a packet once it is complete.
  Without this, a slow ramp would hold the switch until its `TLAST` and the others would overflow.
- **Switch 8:1**: routes by `TDEST` (0..7) and **re-arbitrates only on `TLAST`**.
- **MCDMA**: S2MM only, 8 channels, **64-bit addresses** (the KR260 DDR goes up to
  `0x8_7FFF_FFFF`, and the CMA may be above 4 GB).
- **Registers** on the `ps8_0_axi_periph` interconnect that the base design already has
  (`M_AXI_HPM0_LPD`).
- **Interrupts** on `pl_ps_irq1` (`pl_ps_irq0` belongs to the `axi_intc_0` of the base design).

Address map:

| Block                                                      | Address         | Size | UIO name      |
| ---------------------------------------------------------- | --------------- | ---- | ------------- |
| `axi_intc_0` (base design)                               | `0x8000_0000` | 64K  | —            |
| `axi_mcdma_0`                                            | `0x8001_0000` | 64K  | `mcdma`     |
| `ovf_gpio` (overflow of ramps 5..8)                      | `0x8002_0000` | 64K  | `ovf_gpio`  |
| `ramp_gpio` (ch1: `ctrl`; ch2: overflow of ramps 1..4) | `0x8003_0000` | 64K  | `ramp_gpio` |
| `uf_leds` (base design)                                  | `0x8004_0000` | 64K  | —            |

Interrupts:

| Source                                       | `pl_ps_irq1` bit | GIC        | SPI (device tree) | UIO name                     |
| -------------------------------------------- | ------------------ | ---------- | ----------------- | ---------------------------- |
| `s2mm_ch1_introut` … `s2mm_ch8_introut` | 0 … 7             | 136 … 143 | 104 … 111        | `s2mm_ch1` … `s2mm_ch8` |

**Throughput.** Each ramp produces 400/P MB/s, so the eight together produce **3200/P MB/s**.
The S2MM stream (32 bits at 100 MHz) carries at most 400 MB/s. The default period is
**P = 16** (200 MB/s in total).

---

## Hardware

### Simulate the ramp generator

Before using the ramp in the block design, check it with its testbench
(`Vivado/sim/tb_axis_ramp.vhd`). The testbench enables and stops the ramp, applies back-pressure
and checks every word, the packet boundaries and the `overflow` counter.

1. In Git Bash, from the root of the repository, run:

   ```bash
   ./Vivado/sim/run_tb_axis_ramp.sh
   ```
2. Check the result. It takes about a minute:

   ```
   Note: OK   fase 0: con enable de otros canales no sale nada
   Note: OK   fase 1: 5 paquetes, perdidas 0
   Note: OK   fase 2: se para al final del paquete (48 palabras)
   Note: OK   fase 2: parada de verdad
   Note: OK   fase 3: 10 paquetes, perdidas 0, overflow 0
   Note: OK   fase 4: perdidas en los datos 108 = overflow 108
   Note: OK   fase 4: termina en limite de paquete
   Note: OK   fase 5: rearranque con overflow 0
   Note: TEST PASSED (264 palabras, 0 errores)
   ```

The full log is in `Vivado/sim/work/sim.txt` (ignored by git).

### Why Hog

A Vivado project (`.xpr` and its folders) is hundreds of MB, changes in every build and does not
fit well in git. **Hog** recreates the project from a few text files of the repository:

| File (in `Vivado/`)                        | What it says                                                                                                          |
| -------------------------------------------- | --------------------------------------------------------------------------------------------------------------------- |
| `Top/kr260_mcdma8/hog.conf`                | Part `xck26-sfvc784-2LV-c`, board `kr260_som` 1.1, VHDL, incremental synthesis off, `-bin_file` on              |
| `Top/kr260_mcdma8/list/xil_defaultlib.src` | HDL sources: the ramp and the block design wrapper (the *top*)                                                      |
| `Top/kr260_mcdma8/list/ips.src`            | The block design `BD/kria_bd/kria_bd.bd`                                                                            |
| `Top/kr260_mcdma8/list/constraints.con`    | The `.xdc` files of the base design (fan and LEDs)                                                                  |
| `Top/kr260_mcdma8/post-creation.tcl`       | Runs when the project is created: connection to the KR260 carrier, extensible Vitis platform, automatic compile order |
| `Top/kr260_mcdma8/post-bitstream.tcl`      | Runs after the bitstream: copies `.bit` and XSA to `Vivado/Products/`                                             |

The project is created in `Vivado/Projects/kr260_mcdma8/`, which git ignores. Hog also writes the
**git version** (tag and commit) into the bitstream and checks, before synthesis, that the
project matches the lists.

> **IMPORTANT**
> **Commit before you build.** With uncommitted changes the version comes out as `-dirty`.
> Never run `source Vivado/Hog/Tcl/launch.tcl` from the Vivado Tcl console: Hog ends with `exit`
> and closes Vivado. Hog is always run from Git Bash with `./Vivado/hog.sh`.

### Path A: build by command

1. **Close the Vivado GUI** if this project is open in it.
2. In Git Bash, run:

   ```bash
   ./Vivado/hog.sh WORKFLOW -recreate kr260_mcdma8
   ```

   `-recreate` deletes `Vivado/Projects/kr260_mcdma8`, creates it again from the lists, and runs
   synthesis, implementation and bitstream (about 15 minutes on an 8-core PC).

   Hog prints a few `CRITICAL WARNING`s that are expected: two about `BOARD_CONNECTIONS` and
   `BOARD_PART` (Vivado joins the carrier connection to the board name) and, on a fresh clone
   without a matching tag, `Error while trying to find tag`. Any `ERROR` stops the build.

   > **Note**
   > To follow the build, open a **second Git Bash** in the repository folder and run the
   > command below. Once per second it prints one line: the stage, the time since synthesis
   > started, and the current step of the log (or the first `ERROR`). Stop it with **Ctrl+C**;
   > that does not stop the build.
   >
   > ```bash
   > R=Vivado/Projects/kr260_mcdma8/kr260_mcdma8.runs; while true; do if [ -f $R/impl_1/runme.log ]; then S=implementation; L=$R/impl_1/runme.log; elif [ -f $R/synth_1/runme.log ]; then S=synthesis; L=$R/synth_1/runme.log; else S="creating project"; L=; fi; if [ -n "$L" ]; then E=$(( $(date +%s) - $(stat -c %W $R/synth_1/runme.log) )); P=$(grep -E "^Command:|^Phase [0-9.]+ " "$L" | tail -1 | cut -c1-60); grep -q "write_bitstream completed successfully" "$L" && S=DONE; grep -q "^ERROR" "$L" && P="$(grep -m1 '^ERROR' "$L" | cut -c1-60)"; printf '%s  %-16s %3dm%02ds  %s\n' "$(date +%T)" "$S" $((E/60)) $((E%60)) "$P"; else printf '%s  %s\n' "$(date +%T)" "$S"; fi; sleep 1; done
   > ```
   >
   > ```text
   > 16:14:02  synthesis          1m27s  Phase 2 RTL Elaboration
   > 16:20:45  implementation     8m10s  Phase 4 Rip-up And Reroute
   > ```
   >
   > `DONE` means the bitstream is written; Hog still exports the XSA (about one more minute).
   > If the line stays the same for a long time after synthesis finishes and the Hog window
   > shows no new messages, see [Troubleshooting](#troubleshooting).
   >
3. Check the products:

   ```bash
   ls -l Vivado/Products
   cat Vivado/Products/xsa_version.txt
   ```

   You must see `kr260_mcdma8.bit`, `kria_bd_wrapper.xsa` and `xsa_version.txt`. The version is
   `kr260_mcdma8-` followed by the `git describe` of your commit; it must **not** end in `-dirty`.

Continue with [Software](#software). The block design you just built is the one described in
path B; open `Vivado/Projects/kr260_mcdma8/kr260_mcdma8.xpr` in the GUI if you want to explore it.

### Path B: build the block design in the GUI

#### Step 1. Create the project with Hog

1. With the Vivado GUI **closed**, run in Git Bash:

   ```bash
   ./Vivado/hog.sh CREATE kr260_mcdma8
   ```

   It takes a couple of minutes and must end with:

   ```
   INFO: [Hog:...] KR260 carrier connection: som240_1_connector xilinx.com:kr260_carrier:som240_1_connector:1.0 som240_2_connector xilinx.com:kr260_carrier:som240_2_connector:1.0
   INFO: [Hog:CreateProject-0] Project kr260_mcdma8 created successfully in Projects/kr260_mcdma8.
   ```
2. Open **Vivado 2022.2** and select **File > Project > Open...**. Open
   `Vivado/Projects/kr260_mcdma8/kr260_mcdma8.xpr`.
3. Open **Tools > Settings...** and check the project settings. Hog sets all of them from
   `hog.conf` and `post-creation.tcl`; you do not need to change anything:

   | Page                | Setting                                           | Value                                                                             |
   | ------------------- | ------------------------------------------------- | --------------------------------------------------------------------------------- |
   | **General**   | **Project device / board**                  | **Kria KR260 Robotics Starter Kit SOM**, with its connection to the carrier |
   | **General**   | **Project is an extensible Vitis platform** | On                                                                                |
   | **Synthesis** | **Incremental synthesis**                   | Off                                                                               |
   | **Bitstream** | **-bin_file**                               | On (also writes a `.bin`; this lab does not need it)                            |

   In the **Sources** window, the **Hierarchy** tab must show the compile order as
   **Automatic**.


   > **IMPORTANT**
   > With the compile order in **manual** mode, Vivado ignores module references, and adding the
   > ramp (**Add Module**) fails with `Failed to resolve reference`. If it happens, run
   > `set_property source_mgmt_mode All [current_project]` in the **Tcl Console**.
   >

<!-- SCREENSHOT 03: Tools > Settings > General with the KR260 SOM board, the carrier connection and "Project is an extensible Vitis platform" on. -->

![1797569044921](image/KR260_MCDMA_Lab/1797569044921.png)![1797569062949](image/KR260_MCDMA_Lab/1797569062949.png)

The project already contains the block design of the repository. Remove it so that you can build
your own:

4. In **Sources**, right-click `kria_bd_wrapper` and select **Remove File from Project...**.
   Click **OK**.
5. Right-click `kria_bd` and select **Remove File from Project...**. Click **OK**.
6. **Close Vivado**, and in Git Bash delete the old folder:

   ```bash
   rm -rf Vivado/BD/kria_bd
   ```
7. Open the project again in Vivado.

> **Note**
> Nothing is lost: the original block design stays in git. At any moment
> `git checkout -- Vivado/BD` brings it back, and `git diff` compares yours with it.

#### Step 2. Create the block design and the Kria base design

1. In the **Flow Navigator**, select **IP INTEGRATOR > Create Block Design**.
2. Fill in the dialog:| Field                        | Value                                                      |
   | ---------------------------- | ---------------------------------------------------------- |
   | **Design name**        | `kria_bd`                                                |
   | **Directory**          | **Choose Location...** → `<repository>/Vivado/BD` |
   | **Specify source set** | Design Sources                                             |
3. Click **OK**. An empty block design opens.

<!-- SCREENSHOT 04: Create Block Design dialog with Directory = .../Vivado/BD. -->

![1797569257997](image/KR260_MCDMA_Lab/1797569257997.png)

> **IMPORTANT**
> The directory must be `Vivado/BD`, not `<Local to Project>`. The `.bd` file must end up in
> `Vivado/BD/kria_bd/kria_bd.bd`, inside git; if it is created in `Projects/`, it is lost when
> the project is recreated.

4. In the **Tcl Console**, build the Kria base design inside the empty block design:

   ```tcl
   source [get_property DIRECTORY [current_project]]/../../scripts/kria_bd.tcl
   ```

   The script finds the empty `kria_bd` and builds in it (`Constructing design in IPI design <kria_bd>`): the Zynq UltraScale+ PS, `clk_wiz_0` (`clk_out1` 100 MHz, `clk_out2` 200 MHz),
   `axi_intc_0`, the LEDs and the fan, on `ps8_0_axi_periph` (HPM0_LPD).
5. Click **Regenerate Layout**.

![1797569430316](image/KR260_MCDMA_Lab/1797569430316.png)

<!-- SCREENSHOT 05: the Kria base design right after kria_bd.tcl (Regenerate Layout). -->


> **Note**
> **Shortcut.** Steps 3 to 6 below can also be done by a script. In the Tcl Console run
> `source [get_property DIRECTORY [current_project]]/../../scripts/kr260_mcdma8_add.tcl`, then
> continue at step 7. You can also run it with **Tools > Run Tcl Script...**. Use it to compare
> with your work, or if you run out of time.

The rest is done in two passes: first **add and configure all the blocks** (step 3), then
**connect everything** (step 4), when all the pins exist.

How to work in the canvas:

- **Add an IP**: the **+** button (**Add IP**), type its name and double-click it.
- **Add the ramp** (it is VHDL, not an IP): right-click the canvas → **Add Module...** →
  `axis_ramp`.
- **Rename**: select the block and change **Name** in **Block Properties**. Use **exactly** the
  names of this lab: the checks, the overlay and the programs look for them.
- **Configure**: double-click the block (**Re-customize IP**).
- **Copy a configured block**: select it, **Ctrl+C**, **Ctrl+V**, and rename the copy.
- **Connect**: drag from one pin to another. Interfaces (pins with **+**, like `S_AXIS`) connect
  as a whole.

> **IMPORTANT**
> Do **not** use **Run Connection Automation** or **Run Block Automation**. They choose the
> 200 MHz clock (`clk_out2`) and add blocks that this design does not want.

#### Step 3. Add and configure the blocks

At the end of this step you will have these new blocks, not yet connected:

| Name                                                       | Block                                  | How many |
| ---------------------------------------------------------- | -------------------------------------- | -------- |
| `axis_ramp_0` … `axis_ramp_7`                         | **Add Module** → `axis_ramp`  | 8        |
| `axis_data_fifo_0` … `axis_data_fifo_7`               | **AXI4-Stream Data FIFO**        | 8        |
| `axis_switch_0`                                          | **AXI4-Stream Switch**           | 1        |
| `axi_mcdma_0`                                            | **AXI MCDMA**                    | 1        |
| `axi_mem_intercon`                                       | **AXI Interconnect** (a new one) | 1        |
| `ramp_gpio`, `ovf_gpio`                                | **AXI GPIO**                     | 2        |
| `concat_ovf_lo`, `concat_ovf_hi`, `concat_mcdma_irq` | **Concat**                       | 3        |

1. Double-click `zynq_ultra_ps_e_0` and go to **PS-PL Configuration**:

   | Option                                                              | Value                                  |
   | ------------------------------------------------------------------- | -------------------------------------- |
   | **PS-PL Interfaces > Slave Interface > AXI HP > AXI HP0 FPD** | Enabled (width 128)                    |
   | **General > Interrupts > PL to PS > IRQ1[0-7]**               | 1                                      |
   | General > Interrupts > PL to PS > IRQ0[0-7]                         | Leave it at 1 (used by `axi_intc_0`) |

   New pins appear: `S_AXI_HP0_FPD`, `saxihp0_fpd_aclk` and `pl_ps_irq1[7:0]`.

<!-- SCREENSHOT 06: PS-PL Configuration with AXI HP0 FPD enabled and IRQ1 = 1. -->

![1797569792455](image/KR260_MCDMA_Lab/1797569792455.png)

2. Double-click `ps8_0_axi_periph` and set **Number of Master Interfaces** to **5**. `M00`
   (to `axi_intc_0`) and `M01` (to the LEDs) are already connected: do not touch them.

3. Add the **AXI MCDMA**, name it `axi_mcdma_0`, and configure it:

| Option                                   | Value   |
| ---------------------------------------- | ------- |
| Enable Read Channel (MM2S)               | Off     |
| Write Channel (S2MM): number of channels | 8       |
| Width of Buffer Length Register          | 23      |
| Address Width                            | 64      |
| Everything else                          | Default |
| ---                                      | ---     |

<!-- SCREENSHOT 07: AXI MCDMA configuration (MM2S off, 8 S2MM channels, 23, 64). -->

![1797570098674](image/KR260_MCDMA_Lab/1797570098674.png)

4. Add an **AXI Interconnect**, name it `axi_mem_intercon`, and set **Number of Slave
   Interfaces** = **2** and **Number of Master Interfaces** = **1**. It carries the MCDMA writes
   to DDR.
5. Add an **AXI GPIO**, name it `ramp_gpio`. In the **Board** tab leave **Custom** in both
   channels. In **IP Configuration**:

   | Option                               | Value                                      |
   | ------------------------------------ | ------------------------------------------ |
   | GPIO: **All Outputs**          | On                                         |
   | GPIO: **GPIO Width**           | 32                                         |
   | GPIO: **Default Output Value** | `0x00000000` (ramps stopped at power-up) |
   | **Enable Dual Channel**        | On                                         |
   | GPIO 2: **All Inputs**         | On                                         |
   | GPIO 2: **GPIO Width**         | 32                                         |
6. Add another **AXI GPIO**, name it `ovf_gpio`: **Board** tab **Custom**; **All Inputs** on,
   **GPIO Width** 32, **Enable Dual Channel** off.
7. Add three **Concat** blocks:

   | Name                 | **Number of Ports** | Input widths                  | `dout` |
   | -------------------- | ------------------------- | ----------------------------- | -------- |
   | `concat_ovf_lo`    | 4                         | **8** each (In0 … In3) | 32 bits  |
   | `concat_ovf_hi`    | 4                         | **8** each (In0 … In3) | 32 bits  |
   | `concat_mcdma_irq` | 8                         | 1 each (default)              | 8 bits   |
8. Add the ramp with **Add Module...** → `axis_ramp`, name it `axis_ramp_0` and set its
   `CHANNEL` to **1**. Copy it seven times and set name and `CHANNEL`:
   `axis_ramp_1` → 2, `axis_ramp_2` → 3, … `axis_ramp_7` → 8. Leave `PKT_WORDS` at 512.

   > **Note**
   > `CHANNEL` sets the channel number in the data, `TDEST` (= `CHANNEL − 1`, the MCDMA channel)
   > and the enable bit in `ctrl`. Two ramps with the same `CHANNEL` would write into the same
   > MCDMA channel.
   >
9. Add an **AXI4-Stream Data FIFO**, name it `axis_data_fifo_0`, and set **FIFO depth** =
   **2048** and **Enable packet mode** = **Yes**. Copy it seven times
   (`axis_data_fifo_1` … `axis_data_fifo_7`).
10. Add an **AXI4-Stream Switch**, name it `axis_switch_0`, with **Number of slave interfaces** =
    **8** and **Number of master interfaces** = **1**. The arbitration is set in step 6.

<!-- SCREENSHOT 08: the canvas with all the new blocks added and not yet connected. -->

#### Step 4. Connect the blocks

All new blocks run on **`clk_wiz_0/clk_out1`** (100 MHz) with
**`proc_sys_reset_1/peripheral_aresetn`**. The base design blocks stay on `clk_out2` (200 MHz)
with `proc_sys_reset_2`.

1. **Clocks.** Connect these pins to `clk_wiz_0/clk_out1`:

   | Block                                        | Clock pins                                         |
   | -------------------------------------------- | -------------------------------------------------- |
   | `zynq_ultra_ps_e_0`                        | `saxihp0_fpd_aclk`                               |
   | `ps8_0_axi_periph`                         | `M02_ACLK`, `M03_ACLK`, `M04_ACLK`           |
   | `axi_mcdma_0`                              | `s_axi_lite_aclk`, `s_axi_aclk`                |
   | `axi_mem_intercon`                         | `ACLK`, `S00_ACLK`, `S01_ACLK`, `M00_ACLK` |
   | `ramp_gpio`, `ovf_gpio`                  | `s_axi_aclk`                                     |
   | `axis_ramp_0` … `axis_ramp_7`           | `aclk`                                           |
   | `axis_data_fifo_0` … `axis_data_fifo_7` | `s_axis_aclk`                                    |
   | `axis_switch_0`                            | `aclk`                                           |
2. **Resets.** Connect these pins to `proc_sys_reset_1/peripheral_aresetn`:

   | Block                                        | Reset pins                                                     |
   | -------------------------------------------- | -------------------------------------------------------------- |
   | `ps8_0_axi_periph`                         | `M02_ARESETN`, `M03_ARESETN`, `M04_ARESETN`              |
   | `axi_mcdma_0`                              | `axi_resetn`                                                 |
   | `axi_mem_intercon`                         | `ARESETN`, `S00_ARESETN`, `S01_ARESETN`, `M00_ARESETN` |
   | `ramp_gpio`, `ovf_gpio`                  | `s_axi_aresetn`                                              |
   | `axis_ramp_0` … `axis_ramp_7`           | `aresetn`                                                    |
   | `axis_data_fifo_0` … `axis_data_fifo_7` | `s_axis_aresetn`                                             |
   | `axis_switch_0`                            | `aresetn`                                                    |


   > **Note**
   > `ps8_0_axi_periph` ends up with two clocks: `ACLK`, `S00`, `M00` and `M01` on `clk_out2`,
   > and `M02`…`M04` on `clk_out1`. This is correct. An AXI Interconnect has one clock per port,
   > and Vivado inserts the clock converters by itself. The rule is **each clock with its own
   > reset**.
   >
3. **Registers (AXI-Lite).**

   | From                         | To                         |
   | ---------------------------- | -------------------------- |
   | `ps8_0_axi_periph/M02_AXI` | `axi_mcdma_0/S_AXI_LITE` |
   | `ps8_0_axi_periph/M03_AXI` | `ramp_gpio/S_AXI`        |
   | `ps8_0_axi_periph/M04_AXI` | `ovf_gpio/S_AXI`         |
4. **Data: ramp → FIFO → switch.** For n = 0 … 7, connect `axis_ramp_n/m_axis` to
   `axis_data_fifo_n/S_AXIS`, and `axis_data_fifo_n/M_AXIS` to `axis_switch_0/S0n_AXIS`.
5. **Data: switch → MCDMA → DDR.**

   | From                                   | To                                  |
   | -------------------------------------- | ----------------------------------- |
   | `axis_switch_0/M00_AXIS`             | `axi_mcdma_0/S_AXIS_S2MM`         |
   | `axi_mcdma_0/M_AXI_S2MM` (data)      | `axi_mem_intercon/S00_AXI`        |
   | `axi_mcdma_0/M_AXI_SG` (descriptors) | `axi_mem_intercon/S01_AXI`        |
   | `axi_mem_intercon/M00_AXI`           | `zynq_ultra_ps_e_0/S_AXI_HP0_FPD` |
6. **Ramp control and overflow counters.** In a Concat, `In0` goes to the lowest bits of `dout`.
   The C program reads the counter of channel *n* in byte `(n − 1) mod 4`, so the order matters:

   | From                                                 | To                                          |
   | ---------------------------------------------------- | ------------------------------------------- |
   | `ramp_gpio/gpio_io_o[31:0]` (expand `GPIO`)      | `ctrl` of **all eight** ramps       |
   | `axis_ramp_0/overflow` … `axis_ramp_3/overflow` | `concat_ovf_lo/In0` … `In3`            |
   | `axis_ramp_4/overflow` … `axis_ramp_7/overflow` | `concat_ovf_hi/In0` … `In3`            |
   | `concat_ovf_lo/dout`                               | `ramp_gpio/gpio2_io_i` (expand `GPIO2`) |
   | `concat_ovf_hi/dout`                               | `ovf_gpio/gpio_io_i` (expand `GPIO`)    |
7. **Interrupts.** Connect `axi_mcdma_0/s2mm_chN_introut` to `concat_mcdma_irq/In(N−1)` for
   N = 1 … 8, and `concat_mcdma_irq/dout` to `zynq_ultra_ps_e_0/pl_ps_irq1`. The order matters:
   the overlay gives GIC 136 to channel 1, 137 to channel 2, and so on.

<!-- SCREENSHOT 09: zoom on the ramps, FIFOs and switch connected (data path). -->

#### Step 5. Assign the addresses

1. Open the **Address Editor** tab.

2. Under `zynq_ultra_ps_e_0` → **Data**, set **Master Base Address** and **Range**:

| Interface              | Address                                                         | Range |
| ---------------------- | --------------------------------------------------------------- | ----- |
| axi_intc_0/S_AXI       | 0x8000_0000 (leave it)                                          | 64K   |
| axi_mcdma_0/S_AXI_LITE | 0x8001_0000                                                     | 64K   |
| ovf_gpio/S_AXI         | 0x8002_0000                                                     | 64K   |
| ramp_gpio/S_AXI        | 0x8003_0000                                                     | 64K   |
| uf_leds/S_AXI          | 0x8004_0000 (the base design puts it at 0x800A_0000: change it) | 64K   |
| ---                    | ---                                                             | ---   |

Click **Assign All**. It assigns the MCDMA address spaces (`Data_SG`, `Data_S2MM`) to the DDR
through HP0 (`HP0_DDR_LOW` and `HP0_DDR_HIGH`). Nothing must stay **Unassigned**.

<!-- SCREENSHOT 10: Address Editor with the five peripherals and the MCDMA spaces assigned. -->

![1797571621405](image/KR260_MCDMA_Lab/1797571621405.png)

> **IMPORTANT**
> The addresses of the MCDMA and of the two GPIOs are also written in the overlay
> (`Linux/overlay/kr260_mcdma8.dtsi`). If you change one, change it there too.

#### Step 6. Configure the switch

The switch is configured last, because the GUI only offers *arbitrate on `TLAST`* once it knows
its input carries `TLAST`.

Click **Validate Design** (**F6**) once.

Double-click `axis_switch_0` and set **Arbitrate on TLAST** = **Yes**. Click **OK**.

Double-click `axis_switch_0` again and set:  

| Option                                   | Value   |
| ---------------------------------------- | ------- |
| Arbitrate on maximum number of transfers | 0 (off) |
| M00 Base TDEST                           | 0x0     |
| M00 High TDEST                           | 0x7     |
| ---                                      | ---     |

![1797571814743](image/KR260_MCDMA_Lab/1797571814743.png)

<!-- SCREENSHOT 11: AXI4-Stream Switch configuration (arbitrate on TLAST, High TDEST 0x7). -->

> **IMPORTANT**
> With the default settings the switch re-arbitrates on every word (half the throughput) and
> `M00` only accepts `TDEST` = 0, so the packets of channels 2..8 are **silently discarded**.
> Vivado reports no error in either case: you would only see it on the board. If you
> re-customize the switch later, Vivado puts these values back to their defaults.

4. Make the switch keep these settings when the project is recreated. In the **Tcl Console**,
   run:

   ```tcl
   set_property -dict [list CONFIG.HAS_TLAST {1} CONFIG.TDEST_WIDTH {4} CONFIG.ARB_ON_TLAST {1} CONFIG.ARB_ON_MAX_XFERS {0} CONFIG.M00_AXIS_HIGHTDEST {0x00000007}] [get_bd_cells axis_switch_0]
   ```

   > **Note**
   > The `.bd` file only stores the values you set yourself. `TLAST` reaches the switch by
   > propagation from the FIFOs, so it is not stored. When Hog recreates the project, Vivado
   > applies **Arbitrate on TLAST** before that propagation, ignores it, and the build fails
   > with `ARB_ON_MAX_XFERS ... out of the range`. Setting `HAS_TLAST` by hand stores it in the
   > `.bd`.
   >

#### Step 7. Check the whole design

Paste this script into the **Tcl Console**. It prints the configuration of every new block and
where each clock, reset, `overflow`, `ctrl` and interrupt is connected:

```tcl
foreach {c ps} {axi_mcdma_0 {c_include_mm2s c_num_s2mm_channels c_sg_length_width c_addr_width} axis_switch_0 {NUM_SI NUM_MI HAS_TLAST ARB_ON_TLAST ARB_ON_MAX_XFERS M00_AXIS_HIGHTDEST} axis_data_fifo_0 {FIFO_DEPTH FIFO_MODE} ramp_gpio {C_ALL_OUTPUTS C_GPIO_WIDTH C_IS_DUAL C_ALL_INPUTS_2 C_GPIO2_WIDTH} ovf_gpio {C_ALL_INPUTS C_GPIO_WIDTH} concat_ovf_lo {NUM_PORTS IN0_WIDTH} concat_ovf_hi {NUM_PORTS IN0_WIDTH} concat_mcdma_irq {NUM_PORTS} axi_mem_intercon {NUM_SI NUM_MI} ps8_0_axi_periph {NUM_MI}} { set l {}; foreach p $ps { lappend l "$p=[get_property CONFIG.$p [get_bd_cells $c]]" }; puts "$c: $l" }
for {set n 0} {$n < 8} {incr n} { puts "axis_ramp_$n: CHANNEL=[get_property CONFIG.CHANNEL [get_bd_cells axis_ramp_$n]] overflow -> [get_bd_pins -quiet -of_objects [get_bd_nets -quiet -of_objects [get_bd_pins axis_ramp_$n/overflow]] -filter {DIR == I}]" }
for {set n 1} {$n <= 8} {incr n} { puts "s2mm_ch${n}_introut -> [get_bd_pins -quiet -of_objects [get_bd_nets -quiet -of_objects [get_bd_pins axi_mcdma_0/s2mm_ch${n}_introut]] -filter {DIR == I}]" }
foreach d {concat_ovf_lo/dout concat_ovf_hi/dout concat_mcdma_irq/dout ramp_gpio/gpio_io_o} { puts "$d -> [lsort [get_bd_pins -quiet -of_objects [get_bd_nets -quiet -of_objects [get_bd_pins $d]] -filter {DIR == I}]]" }
foreach c [get_bd_cells {axi_mcdma_0 ramp_gpio ovf_gpio axis_switch_0 axi_mem_intercon axis_ramp_* axis_data_fifo_*}] { foreach p [get_bd_pins -of_objects $c -filter {(TYPE == clk || TYPE == rst) && DIR == I}] { puts "[get_property NAME $c]/[get_property NAME $p] <- [get_bd_pins -quiet -of_objects [get_bd_nets -quiet -of_objects $p] -filter {DIR == O}]" } }
foreach p {zynq_ultra_ps_e_0/saxihp0_fpd_aclk ps8_0_axi_periph/M02_ACLK ps8_0_axi_periph/M03_ACLK ps8_0_axi_periph/M04_ACLK ps8_0_axi_periph/M02_ARESETN ps8_0_axi_periph/M03_ARESETN ps8_0_axi_periph/M04_ARESETN} { puts "$p <- [get_bd_pins -quiet -of_objects [get_bd_nets -quiet -of_objects [get_bd_pins $p]] -filter {DIR == O}]" }
foreach s [lsort [get_bd_addr_segs -of_objects [get_bd_addr_spaces zynq_ultra_ps_e_0/Data]]] { puts "[get_property NAME $s] [get_property OFFSET $s] [get_property RANGE $s]" }
```

Expected output (lines in the middle shortened):

```
axi_mcdma_0: c_include_mm2s=0 c_num_s2mm_channels=8 c_sg_length_width=23 c_addr_width=64
axis_switch_0: NUM_SI=8 NUM_MI=1 HAS_TLAST=1 ARB_ON_TLAST=1 ARB_ON_MAX_XFERS=0 M00_AXIS_HIGHTDEST=0x00000007
axis_data_fifo_0: FIFO_DEPTH=2048 FIFO_MODE=2
ramp_gpio: C_ALL_OUTPUTS=1 C_GPIO_WIDTH=32 C_IS_DUAL=1 C_ALL_INPUTS_2=1 C_GPIO2_WIDTH=32
ovf_gpio: C_ALL_INPUTS=1 C_GPIO_WIDTH=32
concat_ovf_lo: NUM_PORTS=4 IN0_WIDTH=8
concat_ovf_hi: NUM_PORTS=4 IN0_WIDTH=8
concat_mcdma_irq: NUM_PORTS=8
axi_mem_intercon: NUM_SI=2 NUM_MI=1
ps8_0_axi_periph: NUM_MI=5
axis_ramp_0: CHANNEL=1 overflow -> /concat_ovf_lo/In0
...
axis_ramp_7: CHANNEL=8 overflow -> /concat_ovf_hi/In3
s2mm_ch1_introut -> /concat_mcdma_irq/In0
...
s2mm_ch8_introut -> /concat_mcdma_irq/In7
concat_ovf_lo/dout -> /ramp_gpio/gpio2_io_i
concat_ovf_hi/dout -> /ovf_gpio/gpio_io_i
concat_mcdma_irq/dout -> /zynq_ultra_ps_e_0/pl_ps_irq1
ramp_gpio/gpio_io_o -> /axis_ramp_0/ctrl /axis_ramp_1/ctrl ... /axis_ramp_7/ctrl
axi_mcdma_0/axi_resetn <- /proc_sys_reset_1/peripheral_aresetn
axi_mcdma_0/s_axi_aclk <- /clk_wiz_0/clk_out1
...
zynq_ultra_ps_e_0/saxihp0_fpd_aclk <- /clk_wiz_0/clk_out1
...
ps8_0_axi_periph/M04_ARESETN <- /proc_sys_reset_1/peripheral_aresetn
SEG_axi_intc_0_Reg 0x0080000000 0x0000010000
SEG_axi_mcdma_0_Reg 0x0080010000 0x0000010000
SEG_ovf_gpio_Reg 0x0080020000 0x0000010000
SEG_ramp_gpio_Reg 0x0080030000 0x0000010000
SEG_uf_leds_Reg 0x0080040000 0x0000010000
```

Every clock must come from `/clk_wiz_0/clk_out1` and every reset from
`/proc_sys_reset_1/peripheral_aresetn`. No line may be empty after `->` or `<-`.

#### Step 8. Validate, set global synthesis and create the wrapper

1. Click **Validate Design** (**F6**). There must be no errors.
2. In **Sources**, right-click `kria_bd` → **Generate Output Products...**. Under **Synthesis
   Options** select **Global** and click **Generate**. The whole design is then synthesized in a
   single run (`synth_1`) instead of one run per IP. The setting is stored in the `.bd`, so it
   travels with git.
3. Right-click `kria_bd` → **Create HDL Wrapper...** → **Let Vivado manage wrapper and
   auto-update**. `Vivado/BD/kria_bd/hdl/kria_bd_wrapper.vhd` is created and becomes the top
   (in bold).
4. Select **File > Save Block Design** (**Ctrl+S**).

<!-- SCREENSHOT 12: Sources view with kria_bd_wrapper as top (bold) and Validate Design without errors. -->

#### Step 9. Commit and generate the bitstream

The Hog lists already point to `BD/kria_bd/kria_bd.bd` and to the wrapper, so they do not
change.

1. Optionally, click the Hog toolbar button **Check Hog list files and hog.conf**. It must say
   `Design List Files matches project`. It also gives three critical warnings about `hog.conf`
   (`BOARD_CONNECTIONS`, `BOARD_PART`, `BOARD_PART_REPO_PATHS`): they are expected.

   > **IMPORTANT**
   > Do **not** click **Recreate hog.conf**. It writes `BOARD_CONNECTIONS` and a combined
   > `BOARD_PART` into `hog.conf`, and removes its other settings; the next project creation then
   > fails with `The board_part definition was not found`. If you clicked it, run
   > `git checkout -- Vivado/Top/kr260_mcdma8/hog.conf`.
   >
   > You do not need **Recreate Hog list files** either: the lists already point to the block
   > design and the wrapper. If you use it, make sure `kria_bd_wrapper` is in the project and is
   > the top (in bold) first; otherwise the list loses the wrapper and the ramp becomes the top.
   >
2. In Git Bash, check what changed:

   ```bash
   git status --short -uall Vivado
   ```

   Only the block design and its wrapper may appear (everything else Vivado writes in
   `Vivado/BD/kria_bd/` is ignored):

   ```
    M Vivado/BD/kria_bd/hdl/kria_bd_wrapper.vhd
    M Vivado/BD/kria_bd/kria_bd.bd
   ```
3. Commit:

   ```bash
   git add Vivado/BD/kria_bd
   git commit -m "Build the KR260 block design in the GUI"
   ```
4. In Vivado, click **Generate Bitstream** in the **Flow Navigator** and accept running synthesis
   and implementation. It takes 15–25 minutes. Hog checks the project against the lists before
   synthesis and, at the end, `post-bitstream.tcl` copies the products to `Vivado/Products/`:

   ```
   kr260_mcdma8.bit        the bitstream
   kria_bd_wrapper.xsa     the hardware description
   xsa_version.txt         the git version of the build
   ```
5. Open **Open Implemented Design > Report Timing Summary**. **WNS** must be positive (about
   +1 ns). If it is negative, a block is on the wrong clock: go back to step 7.

<!-- SCREENSHOT 13: Report Timing Summary with WNS positive and 0 failing endpoints. -->

![1797572719993](image/KR260_MCDMA_Lab/1797572719993.png)

> **Note**
> If the version in `xsa_version.txt` ends in `-dirty`, you built with uncommitted changes. If
> Vivado rewrote the wrapper after your commit (only the `--Date` lines change), commit it too.

Reference build: WNS +1.0 ns, about 9000 LUT (8 %), 12 600 FF (5 %), 8 URAM (the eight FIFOs),
0 DSP.

![1797572785941](image/KR260_MCDMA_Lab/1797572785941.png)

---

## Software

### Step 10. The C library

The programs are in `Linux/mcdma/`, in three layers:

```
app/        what is tested                ramp_test.c, stream8.c, common.h
  │ uses
  ▼
driver/     the hardware                  mcdma.c/.h (AXI MCDMA, S2MM), ramps.c/.h (ramps + GPIO), regs.h
  ▲ gets pointers and physical addresses; knows nothing about Linux
  │
platform/   how Linux provides them       uio.c/.h (registers, interrupts), dmamem_xrt.c (DMA memory)
sim/        the same, on a PC             sim_platform.c: a model of the design (replaces platform/)
```

- **`driver/`** only knows registers and descriptors. It receives the register window and, per
  channel, the DMA memory with its virtual address (for the CPU) and physical address (for the
  DMA). The same driver would work bare-metal or against the PC model.
  The channel object `s2mm_chan_t` has `init` (build the ring), `set_irq` (coalescing),
  `start` (`CURDESC`, `RS`, fetch, `TAILDESC`), `next_done` (next completed descriptor),
  `rearm` (clear `STATUS`, move `TAILDESC`) and `ack_irq`.
- **`platform/`** is the only part that depends on Linux: `uio_map()` finds a `/dev/uioN` by name
  and maps its registers; `uio_irq_wait_any()` waits on several interrupts at once with `poll()`;
  `dmamem_open()` gets a block of CMA memory from XRT.
- **`app/`** connects both and runs the tests.

> **Note**
> Without a board, the programs can run on a Linux PC against a model of the design:
> `cd Linux/mcdma && make sim && ./sim_stream8 16 8 2000 full`. The model has no real timing, so
> the times and CPU figures it prints mean nothing.

### Step 11. Check the board image

This step does not need the bitstream: do it while Vivado is building.

1. Boot the KR260 with the SD card and log in as `petalinux` (UART or `ssh`). Find its address:

   ```bash
   ip -4 addr
   ```
2. Run this read-only check:

   ```bash
   uname -r
   zcat /proc/config.gz | grep -E "CONFIG_UIO=|UIO_PDRV_GENIRQ|OF_OVERLAY|FPGA_MGR_ZYNQMP"
   ls /proc/device-tree/__symbols__/ | grep -E "^(fpga_full|amba|zynqmp_clk|zynqmp_reset|gic)$"
   which gcc make dtc fpgautil xmutil
   ls /usr/include/xrt/xrt/xrt_bo.h /usr/lib/libxrt_coreutil.so*
   find /lib/modules/$(uname -r) -name "zocl*"
   grep -i cma /proc/meminfo
   sudo xmutil listapps
   ```

What to look for:

| Check                     | Expected                                                                                                   |
| ------------------------- | ---------------------------------------------------------------------------------------------------------- |
| Labels in `__symbols__` | All five: `amba`, `fpga_full`, `gic`, `zynqmp_clk`, `zynqmp_reset`. The overlay attaches to them |
| `UIO_PDRV_GENIRQ`       | `=m` or `=y`: both work with `uio_bind.sh`                                                           |
| `which`                 | A path for each of the six tools                                                                           |
| XRT                       | `xrt_bo.h` and `libxrt_coreutil.so` exist; `zocl.ko` is found                                        |
| `CmaTotal`              | Large (about 900 MB)                                                                                       |
| `xmutil listapps`       | Which app is loaded in the PL (column *Active*): it is unloaded in step 14                               |

> **Note**
> On the `Kria_Petalinux_OS` image the root file system is on the SD card (`/dev/sda2`), so the
> files you copy to `/home/petalinux` survive a reboot. Check with `mount | grep " on / "`.

<!-- SCREENSHOT 14: terminal with the output of the board image check. -->

![Board check](images/14_board_check.png)

### Step 12. Name the bitstream for the FPGA Manager

The Kria app loader (`xmutil`, through the Linux FPGA Manager) loads the bitstream file named in
the overlay, `kr260_mcdma8.bit.bin`. The `.bit` that Vivado writes is accepted as it is, with its
header: only the name changes. On the PC, in Git Bash, copy it to an output folder (ignored by
git) with that name:

```bash
mkdir -p Linux/overlay/out
cp Vivado/Products/kr260_mcdma8.bit Linux/overlay/out/kr260_mcdma8.bit.bin
ls -l Linux/overlay/out
```

The file is about 4.16 MB (4 156 431 bytes). Its name must be `kr260_mcdma8.bit.bin`: it is the
`firmware-name` in the overlay.

> **Note**
> You may find guides that convert the bitstream with
> `bootgen -arch zynqmp -process_bitstream bin` first. That also works (it removes the header
> and reverses the bytes of each 32-bit word), but it is not needed on the KR260: the `.bit`
> renamed is loaded and passes all the tests of this lab. The `.bin` that Vivado writes with
> **-bin_file** is not used either.

### Step 13. The device tree overlay

Open `Linux/overlay/kr260_mcdma8.dtsi`. It attaches to nodes of the board's device tree through
their labels:

| Fragment                                                                            | Purpose                                                                                 |
| ----------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------- |
| `&fpga_full`: `firmware-name`, `resets`                                       | Program the PL with `/lib/firmware/.../kr260_mcdma8.bit.bin`; the four PL reset lines |
| `afi0` (`xlnx,afi-fpga`)                                                        | Width of the PS-PL AXI ports: HP0 128 bits, HPM FPD 128, HPM0_LPD 32, as in the design  |
| `clocking0` (`xlnx,fclk`)                                                       | `pl_clk0` = clock 71 of `zynqmp_clk` at 100 MHz (input of `clk_wiz_0`)            |
| `zyxclmm_drm` (`xlnx,zocl`)                                                     | The XRT driver: creates `/dev/dri/renderD128`, where the program gets DMA memory      |
| `mcdma@80010000`, `ovf_gpio@80020000`, `ramp_gpio@80030000` (`generic-uio`) | The registers, mapped with `mmap()`                                                   |
| `s2mm_ch1` … `s2mm_ch8` (`generic-uio`, `interrupts = <0 104..111 4>`)     | One interrupt per channel: `0` = SPI, `104` = 136 − 32, `4` = level high         |

> **IMPORTANT**
> Do not add `#address-cells` or `#size-cells` to `&fpga_full`: an overlay cannot change those
> properties of an existing node, and the kernel rejects the whole overlay.

### Step 14. Copy the files and load the design

1. On the PC, in Git Bash, set the board address found in step 11 (here, an example) and copy
   the files. `scp` asks for the password of `petalinux`. Use `-O`, because some images do not
   have `sftp-server`:

   ```bash
   BOARD=petalinux@192.168.1.100
   scp -O Linux/overlay/out/kr260_mcdma8.bit.bin Linux/overlay/kr260_mcdma8.dtsi Linux/overlay/shell.json Linux/overlay/uio_bind.sh $BOARD:~/
   scp -O -r Linux/mcdma $BOARD:~/
   ```
2. On the board, compile the overlay. `-@` keeps the label references, which the kernel resolves
   when the overlay is applied:

   ```bash
   cd ~
   dtc -@ -I dts -O dtb -o kr260_mcdma8.dtbo kr260_mcdma8.dtsi
   ```

   > **Note**
   > `dtc` prints many warnings (`reg_format`, `avoid_default_addr_size`, `Could not get phandle node`, `Missing interrupt-parent`, `Failed prerequisite`). They are expected: when compiling
   > an overlay, `dtc` does not know the `amba` node or the labels of the board. The kernel uses
   > the real ones when the overlay is applied.
   >
3. Install the design as a Kria app and load it:

   ```bash
   sudo mkdir -p /lib/firmware/xilinx/kr260_mcdma8
   sudo cp kr260_mcdma8.bit.bin kr260_mcdma8.dtbo shell.json /lib/firmware/xilinx/kr260_mcdma8/
   sudo xmutil unloadapp
   sudo xmutil loadapp kr260_mcdma8
   ```
4. Check that the PL is programmed and the new nodes exist:

   ```bash
   cat /sys/class/fpga_manager/fpga0/state
   ls /proc/device-tree/axi/ | grep -E "clocking0|afi0|zyxclmm|mcdma|gpio|s2mm"
   ls /dev/dri
   ```

   Expected: `operating`, the nodes of the overlay, and `renderD128` in `/dev/dri`. In `dmesg`
   there must be no `OF: overlay: ERROR`.
5. Bind the `generic-uio` nodes to the UIO driver:

   ```bash
   sudo sh ~/uio_bind.sh
   grep s2mm /proc/interrupts
   ```

   The script lists every UIO device. Ours are `mcdma`, `ovf_gpio`, `ramp_gpio` and `s2mm_ch1`
   … `s2mm_ch8` (11 devices; the image may already have others, such as four `axi-pmon`). The
   `grep` shows eight lines, GIC 136 … 143, with their counters at 0.

<!-- SCREENSHOT 15: terminal with xmutil loadapp, uio_bind.sh and /proc/interrupts. -->

![Design loaded](images/15_loadapp_uio.png)

6. Compile the programs:

   ```bash
   cd ~/mcdma
   find . -type f -exec touch {} +
   make
   ```

   `touch` avoids *clock skew* warnings if the board clock is wrong. It must compile without
   warnings and produce `ramp_test` and `stream8`.

> **Note**
> After a reboot, repeat only steps 14.3 (from `xmutil unloadapp`) and 14.5.

---

## Testing

### Stage 1: one ramp, by polling (`ramp_test`)

Ramp 1 at P = 100 (1 µs per sample), 8 packets of 2 KB in 8 descriptors of channel 1. The program
polls the descriptors and checks **every** sample.

```bash
sudo ./ramp_test
```

Expected output (the UIO numbers and the physical address depend on the image):

```
=== stage 1: PL ramp -> S2MM ch1, polling ===
mcdma: /dev/uio4, 65536 bytes of registers
ramp_gpio: /dev/uio6, 65536 bytes of registers
ovf_gpio: /dev/uio5, 65536 bytes of registers
DMA memory (CMA through XRT): phys 0x003FA00000, 17024 bytes, uncached
after reset:
S2MM: CCR 0x00010100  CSR 0x00000001 Halted  CHEN 0x00000001  ERR 0x00000000  dropped (total) 0
ch1: CR 0x00010100  SR 0x00010101
ch1: 8 BDs at 0x003FA00000, buffers at 0x003FA00200
  BD 0: STATUS 0x8C000800 2048 bytes | TID 1 TDEST 0 TUSER 0 | 0x10000000 .. 0x100001FF
  BD 1: STATUS 0x8C000800 2048 bytes | TID 1 TDEST 0 TUSER 1 | 0x10000200 .. 0x100003FF
  ...
  BD 7: STATUS 0x8C000800 2048 bytes | TID 1 TDEST 0 TUSER 7 | 0x10000E00 .. 0x10000FFF
ch1: 8/8 packets in 4102 us (ramp alone 4096 us), bad 0, TUSER wrong 0, wrong channel 0, first sample 0, gaps 0, ramp overflow 0, dropped after the last BD 1
...
PASS
```

How to read it:

- `STATUS 0x8C000800`: `Cmplt`, `SOF` and `EOF`, and 0x800 = 2048 bytes.
- `0x10000000 .. 0x100001FF`: channel 1 in `[31:28]`, samples 0 … 511. BD 1 continues at 512.
- `dropped after the last BD 1`: when the ramp is stopped it finishes the packet in progress, and
  the MCDMA drops it because channel 1 has no descriptors left.

### Stage 2: eight ramps, continuous, with interrupts (`stream8`)

```
sudo ./stream8 [period] [coalescing] [packets] [full]        defaults: 16 8 2000
```

- A **ring of 128 descriptors per channel**. Each completed packet is checked (status, `TID` and
  `TDEST`, jumps in `TUSER`, first and last sample) and its descriptor goes **back to the DMA at
  once**.
- **Coalescing > 0**: the program sleeps in `poll()` on the eight `/dev/uioN`. For each channel
  that is ready it acknowledges the interrupt (**before** walking the ring, so that a packet
  arriving meanwhile is not missed), walks the ring, and re-enables the interrupt.
- **Coalescing = 0**: polling, one core at 100 %.
- It measures the **CPU time** of the process.

#### Test 1: default settings

```bash
grep s2mm /proc/interrupts
sudo ./stream8
grep s2mm /proc/interrupts
```

Expected output (shortened; times and CPU vary a little from run to run):

```
=== stage 2: 8 PL ramps -> S2MM ch1..8, rings of 128 BDs, interrupts through UIO ===
...
period 16 (160 ns per sample, 200 MB/s in all), 2000 packets of 2048 bytes per channel, coalescing 8: ramps alone 163840 us
ch1: 2000/2000 packets, done at 163876 us, 250 interrupts (up to 9 packets each), bad 0, TUSER jumps 0, gaps 0, last sample 1023999, ramp overflow 0
...
ch8: 2000/2000 packets, done at 163983 us, 250 interrupts (up to 9 packets each), bad 0, TUSER jumps 0, gaps 0, last sample 1023999, ramp overflow 0
total: 16000 packets, 32768000 bytes in 163983 us = 200 MB/s, dropped by S2MM 0, error interrupts 0
CPU: ... (15 %), ... wake-ups, ... voluntary context switches
...
PASS
```

Each `s2mm_chN` line of `/proc/interrupts` must go up by exactly **250** (2000 packets / 8).

<!-- SCREENSHOT 16: terminal with stream8 PASS and /proc/interrupts before and after. -->

![stream8 test 1](images/16_stream8_pass.png)

#### Test 2: interrupt coalescing and CPU load

```bash
sudo ./stream8 16 0
sudo ./stream8 16 1
sudo ./stream8 16 8
sudo ./stream8 16 40
```

Write down the CPU figure of each run in this table:

| Coalescing  | Interrupts per channel | CPU (%) |
| ----------- | ---------------------- | ------- |
| 0 (polling) | 0                      |         |
| 1           | 2000                   |         |
| 8           | 250                    |         |
| 40          | 50                     |         |

All four must PASS: walking the ring always collects every completed packet, whatever the
coalescing.

#### Test 3: find the bandwidth limit

```bash
sudo ./stream8 12
sudo ./stream8 10
sudo ./stream8 8
```

These are 267, 320 and 400 MB/s. The S2MM stream cannot sustain 400 MB/s, so **P = 8 must FAIL**,
with `gaps` and `ramp overflow` 255. How to read a FAIL:

| Symptom                                                | Meaning                                                                          |
| ------------------------------------------------------ | -------------------------------------------------------------------------------- |
| `gaps` > 0, `ramp overflow` > 0, `TUSER jumps` 0 | The S2MM is too slow: the ramps lose samples (bandwidth)                         |
| `TUSER jumps` > 0, `dropped` > 0                   | Whole packets dropped: the CPU did not re-arm the ring in time                   |
| `bad` > 0                                            | Error status or wrong channel: check the switch (`TDEST`)                      |
| `timeout: no interrupt in 1 s`                       | No interrupts: `/proc/interrupts`, `uio_bind.sh`, SPI numbers of the overlay |

#### Test 4: check every sample (`full`)

The quick check of test 1 reads only the first and the last sample of each packet. It finds any
lost sample, but not a corrupted word in the middle. With `full`, each channel gets one
descriptor per packet (no re-arming), and at the end the program reads **all 1 024 000 samples of
each channel**:

```bash
sudo ./stream8 10 8 2000 full
```

Expected end of the output:

```
full check: every sample of the 2000 packets of each channel
ch1: 1024000 words, wrong 0, missing samples 0 in 0 holes (largest 0)
...
ch8: 1024000 words, wrong 0, missing samples 0 in 0 holes (largest 0)
full check took ... us
PASS
```

The check takes about one second (8 million uncached reads).

### Troubleshooting

| Symptom                                                                                        | Probable cause                                                                                 | What to do                                                                                                              |
| ---------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------- |
| `no UIO device named mcdma`                                                                  | Overlay not applied, or nodes without driver                                                   | Step 14.4 (`dmesg`), step 14.5 (`uio_bind.sh`)                                                                      |
| `xrtDeviceOpen(0) failed`                                                                    | No `/dev/dri/renderD128`: `zocl` not loaded                                                | `sudo modprobe zocl`, `dmesg`                                                                                       |
| `xrtBOAlloc(...) failed`                                                                     | Not enough CMA                                                                                 | `grep -i cma /proc/meminfo`                                                                                           |
| `MCDMA reset did not finish`                                                                 | PL not programmed or without clock                                                             | `fpga0/state`; `clocking0` in `/proc/device-tree/axi/`                                                            |
| `Reference to non-existent node or label` in `dmesg`                                       | A label does not exist in this image                                                           | Step 11: find the real name in `__symbols__`                                                                          |
| `Region already has overlay applied`                                                         | Another app, or a failed attempt, is still loaded                                              | `sudo xmutil unloadapp`; if it persists, reboot                                                                       |
| Only channel 1 receives data                                                                   | Switch with `TDEST` 0..0                                                                     | Hardware step 7 (Tcl check)                                                                                             |
| Half the expected bandwidth                                                                    | Switch arbitrating on every word                                                               | Hardware step 6                                                                                                         |
| `write_hw_platform failed in separate Vivado instance: child killed: segmentation violation` | The second Vivado that exports the XSA crashed at start-up (seen once, not repeatable)         | Run the `WORKFLOW` again; delete the `hs_err_pid*.dmp` it leaves in `Vivado/`                                     |
| Hog stops after `synth_1 progress: 100%` with no new messages for many minutes               | A `git` command run by Hog to compute the version did not return (seen once, not repeatable) | Stop it with **Ctrl+C**, close other programs using the repository (editors with git), run the `WORKFLOW` again |
| `The board_part definition was not found` when creating the project                          | **Recreate hog.conf** was used                                                           | `git checkout -- Vivado/Top/kr260_mcdma8/hog.conf`                                                                    |
| `ARB_ON_MAX_XFERS ... out of the range` when creating the project                            | Switch saved without `HAS_TLAST`                                                             | Hardware step 6.4, save, commit                                                                                         |

---

## Tasks

1. **Coalescing.** Complete the table of test 2. Fit the CPU time per run as *a* × interrupts +
   *b* × packets and estimate the cost of one interrupt and of one packet in microseconds.
2. **Bandwidth.** With P = 8, compute the sustained throughput of the S2MM from the fraction of
   samples lost. Run `sudo ./stream8 8 8 2000 full` and look at where the holes are and how big
   they are. Why does the first part of the run lose nothing?
3. **Ring margin.** At P = 10, how long can the program sleep before a ring of 128 descriptors
   runs out? Compare it with the largest *packets per interrupt* value reported by `stream8`.
4. **Fewer channels.** Change the `ctrl` word so that only ramps 1, 3, 5 and 7 run (look at
   `driver/ramps.c` and `app/stream8.c`). What is now the smallest period without losses?

## Optional challenge

Make the packet size a run-time parameter. Today `PKT_WORDS` is a generic of `axis_ramp`
(512 words). Change the ramp so that the packet length comes from a new AXI GPIO register, rebuild
the hardware with Hog, and adapt `stream8` so that it checks packets of any length. Measure the
CPU load with packets of 256, 512 and 2048 words at the same throughput, and explain the result
with the model of task 1.

---

## Reference results

Measured on a KR260 with PetaLinux 2022.2 (kernel 5.15.36, XRT 2.14):

| Test                             | Result                                                                          |
| -------------------------------- | ------------------------------------------------------------------------------- |
| `ramp_test`                    | PASS, 8/8 packets in 4102 µs, 1 dropped after the last descriptor              |
| `stream8` (P 16, coalescing 8) | PASS, 8 × 2000 packets, 250 interrupts per channel, CPU about 15 %             |
| `stream8 16 0` (polling)       | PASS, CPU 100 %                                                                 |
| `stream8 10 8 2000 full`       | PASS, 8 192 000 samples checked, wrong 0, missing 0                             |
| `stream8 8`                    | FAIL as expected: about 4.7 % of the samples lost, S2MM sustains about 381 MB/s |
