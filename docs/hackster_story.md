# Hackster.io story: draft

Draft of the project page on Hackster.io, one section per field of the Hackster project editor.
Copy each part into its field. Images are linked from this folder: upload them in the editor
where each `![...]` appears.

---

## Project name

Multichannel Data Capture with AXI MCDMA using Petalinux 2022.2 in Kria KR260

## Elevator pitch

Eight data sources in the PL, one multichannel DMA and a user-space C program in Petalinux that
captures them all at 200 MB/s, without writing a kernel driver.

## Cover image

`docs/images/01_kr260_setup.png`

## Difficulty, type and time

| Field      | Value                                              |
| ---------- | -------------------------------------------------- |
| Difficulty | Advanced                                           |
| Type       | Full instructions provided                         |
| Time       | 4 hours (about 1 hour with the prebuilt bitstream) |

## Tags

`kria`, `kr260`, `zynq ultrascale+`, `fpga`, `dma`, `axi`, `vhdl`, `petalinux`,
`data acquisition`, `uio`

---

## Things used in this project

### Hardware components

| Component                                                   | Quantity |
| ----------------------------------------------------------- | -------- |
| AMD Kria KR260 Robotics Starter Kit                         | 1        |
| microSD card with the Petalinux 2022.2 image for the KR260  | 1        |
| Ethernet cable                                              | 1        |

### Software apps and online services

| Software                                       | Use                                                    |
| ---------------------------------------------- | ------------------------------------------------------ |
| AMD Vivado Design Suite 2022.2                 | Block design, synthesis, bitstream and XSA             |
| AMD Petalinux 2022.2 (KR260 starter kit image) | Linux on the board, with XRT and `xmutil`              |
| Hog (HDL on git)                               | Recreates the Vivado project from git with one command |
| Git for Windows (Git Bash)                     | Shell on the PC                                        |

---

## Story

Before starting, you can review my previous tutorials with the KR260, where I configure the
[AXI UART Lite](https://www.hackster.io/fabioc9675/empowering-dune-axi-uartlite-using-petalinux-2022-2-in-kria-7e11cf)
and the
[AXI IIC](https://www.hackster.io/fabioc9675/empowering-dune-axi-iic-using-petalinux-2022-2-in-kria-a71f25)
peripherals from the PL and use them from Petalinux. This tutorial goes one step further: instead
of a slow peripheral, the PL now produces a continuous stream of data that must reach the DDR
memory without losing a single sample.

A data acquisition system rarely has a single source. Detectors, ADCs and sensors produce samples
continuously and in parallel, and the processor cannot copy every one of them: a DMA engine must
write them to memory, and the software only checks and uses the result. When there are many
channels, one DMA per channel wastes logic and interrupts. The **AXI MCDMA** (*Multichannel
DMA*) solves this with a single IP core that serves up to 16 channels, each one with its own
buffers and its own interrupt.

In this tutorial, I will guide you through the design of an eight-channel capture system on the
KRIA KR260. Eight ramp generators in the PL play the role of eight ADCs. Their streams are merged
by an AXI4-Stream switch and written to DDR by the AXI MCDMA, each channel to its own buffers.
On the PS side, a C program in Petalinux 2022.2 controls the MCDMA, waits for its interrupts and
checks every sample, using a Device Tree Overlay, UIO and XRT. **No kernel driver is written.**

Also, please visit the following links containing important information:

- [AXI MCDMA LogiCORE IP Product Guide (PG288)](https://docs.amd.com/r/en-US/pg288-axi-mcdma)
- [The Userspace I/O HOWTO (Linux kernel documentation)](https://www.kernel.org/doc/html/latest/driver-api/uio-howto.html)
- [Hog, HDL on git](https://hog.readthedocs.io)
- The complete code and the step-by-step lab of this project:
  [KR260_MultichannelDma_prj on GitHub](https://github.com/fabioc9675/KR260_MultichannelDma_prj)

### Summary

This tutorial covers the full chain: a VHDL data source, the block design with the AXI MCDMA, a
reproducible Vivado build with Hog, the Device Tree Overlay, the loading of the design with
`xmutil`, and two test programs in C. At the end, the eight channels move 200 MB/s to DDR with
every sample verified, and the CPU spends less than 16 % of its time doing it.

### The data source: a ramp generator in VHDL

Each channel has a ramp generator (`Vivado/src/axis_ramp.vhd`) with an AXI4-Stream output. Every
P clock cycles of 100 MHz it produces one 32-bit sample: the channel number in bits `[31:28]` and
a sample counter in `[27:0]`. Every 512 samples it closes a packet of 2 KB with `TLAST`. Because
the value is a ramp, the software can check in DDR that no sample was lost, duplicated or
corrupted.

The generator also tags its packets on the AXI4-Stream sideband:

| Signal  | Value          | Use                                            |
| ------- | -------------- | ---------------------------------------------- |
| `TDEST` | channel − 1    | Selects the MCDMA channel (0 → channel 1, …)   |
| `TID`   | channel        | Stored by the MCDMA with the packet            |
| `TUSER` | packet number  | Lets the software detect a missing packet      |

Like a real ADC, the ramp **does not wait**: if its output is busy when a sample is due, the
sample is lost and an 8-bit overflow counter goes up. The enables and the period P of the eight
ramps come from an AXI GPIO, and the overflow counters are read through two more GPIO inputs.

The repository includes a self-checking testbench. In Git Bash, from the root of the repository:

```bash
./Vivado/sim/run_tb_axis_ramp.sh
```

It finishes with `TEST PASSED` after checking every word, the packet boundaries and the overflow
counter.

### Hardware design

The design is built on top of the Kria base design (clock wizard, interrupt controller, user LEDs
and fan control) and adds the capture system:

```
 axis_ramp x8 ──▶ FIFO 2048 (packet mode) x8 ──▶ AXIS switch 8:1 ──▶ AXI MCDMA S2MM ──▶ HP0 ──▶ DDR
      ▲                                           (TDEST, TLAST)      8 channels, SG        │
      │ ramp_gpio: enables + period                                    s2mm_ch1..8_introut ──▶ GIC
```

![Block design](images/02_BlockDesign.png)

The IP Cores are configured as follows:

| IP Core                | Settings                                                                                   |
| ---------------------- | ------------------------------------------------------------------------------------------ |
| AXI4-Stream Data FIFO  | Depth 2048, **packet mode** on                                                             |
| AXI4-Stream Switch     | 8 slave interfaces, 1 master, **arbitrate on TLAST**, no limit on transfers, `TDEST` 0..7 |
| AXI MCDMA              | MM2S off, **8 S2MM channels**, scatter-gather, 64-bit addresses                            |
| Zynq UltraScale+ (PS)  | AXI HP0 FPD enabled, `IRQ1` (`pl_ps_irq1`) enabled                                         |

Two of these settings are easy to get wrong, and Vivado does not warn about either of them:

- **Packet mode in the FIFOs.** The switch only sees a packet once it is complete in its FIFO.
  Without it, a slow ramp would hold the switch until its `TLAST` and the other seven would
  overflow.
- **The AXI4-Stream Switch.** With its default settings it re-arbitrates on every word (half the
  throughput), and its output only accepts `TDEST` = 0, so the packets of channels 2 to 8 are
  **silently discarded**. You would only find out on the board.

![AXI4-Stream switch configuration](image/KR260_MCDMA_Lab/1797571814743.png)

The eight interrupts of the MCDMA (`s2mm_ch1_introut` … `s2mm_ch8_introut`) go through a Concat
block to `pl_ps_irq1`, where they become GIC interrupts 136 to 143. `pl_ps_irq0` stays with the
AXI Interrupt Controller of the base design. The Address Editor assigns these addresses:

| IP Core       | Address       | Size |
| ------------- | ------------- | ---- |
| `axi_mcdma_0` | `0x80010000`  | 64K  |
| `ovf_gpio`    | `0x80020000`  | 64K  |
| `ramp_gpio`   | `0x80030000`  | 64K  |

### How the MCDMA works: scatter-gather in a few lines

The MCDMA has no fixed destination address. Each channel follows a **ring of descriptors** in DDR,
64 bytes each, prepared by the software. A descriptor holds the physical address of its buffer
and the address of the next descriptor. When a packet arrives, the MCDMA writes it to the buffer
and fills in the descriptor: the status, the number of bytes, and the `TID`, `TDEST` and `TUSER`
of the packet. A complete 2 KB packet leaves `STATUS = 0x8C000800`.

Two registers per channel control the ring: `CURDESC`, where the DMA starts, and `TAILDESC`, how
far it may go. In continuous mode the program waits for completed descriptors, checks the packet,
clears the descriptor and moves `TAILDESC` forward, so the DMA always has free buffers ahead.
With **interrupt coalescing** set to 8, each channel interrupts once every 8 packets instead of
once per packet.

### Building the project with Hog

The Vivado project is managed with **Hog**, so the repository keeps only text sources: the block
design, the VHDL, the Tcl scripts and the project settings. One command in Git Bash recreates the
project, runs synthesis and implementation, and writes the bitstream and the XSA:

```bash
git clone --recurse-submodules https://github.com/fabioc9675/KR260_MultichannelDma_prj.git
cd KR260_MultichannelDma_prj
./Vivado/hog.sh WORKFLOW -recreate kr260_mcdma8
```

The build takes about 15 minutes. When it finishes, the products are in `Vivado/Products/`:

```bash
ls Vivado/Products
```

```
kr260_mcdma8.bit  kria_bd_wrapper.xsa  xsa_version.txt
```

The design closes timing at 100 MHz with about 1 ns of slack and uses less than 8 % of the K26
logic:

| Resource  | Used   | Available | %    |
| --------- | ------ | --------- | ---- |
| CLB LUTs  | 8 993  | 117 120   | 7.7  |
| Registers | 12 641 | 234 240   | 5.4  |
| URAM      | 8      | 64        | 12.5 |
| Block RAM | 2.5    | 144       | 1.7  |

![Implemented design and utilization](image/KR260_MCDMA_Lab/1797572785941.png)

If you prefer to build the block design yourself, block by block in the Vivado GUI, the lab in
the repository explains every step, with a Tcl script that checks all the settings. And if you
only want to try the software, the bitstream and the XSA are already in `Vivado/Products/`.

### Device Tree Overlay for the PL

In my previous tutorials I generated the Device Tree with `xsct` (`createdts`) and then edited
the `pl.dtsi`. Here I write the overlay by hand (`Linux/overlay/kr260_mcdma8.dtsi`), for one
reason: the generated node of the MCDMA has the `compatible` string of the kernel driver
`xilinx_dma`, which would take the MCDMA for itself. That driver serves other kernel drivers, not
user programs. Instead, the overlay describes every block as a `generic-uio` node, so that each
one appears in `/dev` as a UIO device:

```dts
mcdma@80010000 {
    compatible = "generic-uio";
    reg = <0x0 0x80010000 0x0 0x10000>;
};
```

Each MCDMA channel gets its own node with its interrupt:

```dts
/* One interrupt per S2MM channel: pl_ps_irq1[7:0] = GIC 136..143 = SPI 104..111, level high */
s2mm_ch1 { compatible = "generic-uio"; interrupt-parent = <&gic>; interrupts = <0 104 4>; };
```

The overlay also programs the PL with the bitstream, sets the PL clock to 100 MHz, sets the width
of the AXI ports, and adds the XRT driver (`zocl`). The C program uses three standard Linux
mechanisms:

| Mechanism               | What it gives the program                                                                |
| ----------------------- | ---------------------------------------------------------------------------------------- |
| UIO (`generic-uio`)     | `mmap()` of `/dev/uioN` gives the registers; `read()` waits for the interrupt            |
| XRT (`zocl`)            | Physically contiguous, uncached memory from the CMA, with its physical address           |
| `poll()`                | Waits for the eight channel interrupts at once, in a single thread                       |

XRT gives the DMA memory in three calls:

```c
bo = xrtBOAlloc(dev, size, 0, 0); /* flags 0 = normal: CMA, mapped without CPU cache */
d->virt = xrtBOMap(bo);
d->phys = xrtBOAddress(bo);
```

Remember the `shell.json` file, already in `Linux/overlay/`:

```json
{
    "shell_type" : "XRT_FLAT",
    "num_slots": "1"
}
```

### Send the files to the KR260

The bitstream does not need any conversion: the `.bit` that Vivado writes is loaded as it is,
renamed to `kr260_mcdma8.bit.bin`, the name that the overlay expects. From the root of the
repository, in Git Bash (use the IP address of your KR260):

```bash
BOARD=petalinux@192.168.1.100
scp -O Vivado/Products/kr260_mcdma8.bit $BOARD:~/kr260_mcdma8.bit.bin
scp -O Linux/overlay/kr260_mcdma8.dtsi Linux/overlay/shell.json Linux/overlay/uio_bind.sh $BOARD:~/
scp -O -r Linux/mcdma $BOARD:~/
```

### Run PL Design on KR260

This part of the tutorial is executed in the KRIA KR260. Connect to it through SSH:

```bash
ssh petalinux@192.168.1.100
```

Compile the Device Tree Overlay in the board. `dtc` prints several warnings: they are expected,
because the labels of the board's device tree are resolved when the overlay is applied:

```bash
dtc -@ -I dts -O dtb -o kr260_mcdma8.dtbo kr260_mcdma8.dtsi
```

Create a directory in `/lib/firmware/xilinx` with the name of the application, and copy the
files into it:

```bash
sudo mkdir -p /lib/firmware/xilinx/kr260_mcdma8
sudo cp kr260_mcdma8.bit.bin kr260_mcdma8.dtbo shell.json /lib/firmware/xilinx/kr260_mcdma8/
```

At this stage, the PL design appears as an accelerated application:

```bash
sudo xmutil listapps
```

Unload the default application, then load the PL design, which programs the bitstream into the
PL and applies its Device Tree Overlay:

```bash
sudo xmutil unloadapp
sudo xmutil loadapp kr260_mcdma8
```

Verify that the PL is programmed:

```bash
cat /sys/class/fpga_manager/fpga0/state
```

You should receive the following response:

```
operating
```

Now bind the `generic-uio` nodes to the UIO driver and check the eight interrupts:

```bash
sudo sh ~/uio_bind.sh
grep s2mm /proc/interrupts
```

The script lists the UIO devices: `mcdma`, `ovf_gpio`, `ramp_gpio` and `s2mm_ch1` … `s2mm_ch8`.
The second command shows eight lines, GIC 136 to 143, with their counters at 0.

Finally, compile the test programs:

```bash
cd ~/mcdma
make
```

### Testing the AXI MCDMA

**Test 1: one channel, by polling.** Ramp 1 writes 8 packets of 2 KB in 8 descriptors of
channel 1, and the program checks every sample:

```bash
sudo ./ramp_test
```

```
=== stage 1: PL ramp -> S2MM ch1, polling ===
mcdma: /dev/uio4, 65536 bytes of registers
ramp_gpio: /dev/uio6, 65536 bytes of registers
ovf_gpio: /dev/uio5, 65536 bytes of registers
...
  BD 0: STATUS 0x8C000800 2048 bytes | TID 1 TDEST 0 TUSER 0 | 0x10000000 .. 0x100001FF
...
ch1: 8/8 packets in 4102 us (ramp alone 4096 us), bad 0, TUSER wrong 0, wrong channel 0, first sample 0, gaps 0, ramp overflow 0, dropped after the last BD 1
PASS
```

Each descriptor shows `STATUS 0x8C000800` (complete, 2048 bytes) with the sideband of its packet,
and the samples go from `0x10000000` (channel 1, sample 0) upwards.

**Test 2: eight channels, continuous, with interrupts.** The eight ramps run at P = 16 (200 MB/s
in total), each channel with a ring of 128 descriptors, 2000 packets per channel and an interrupt
every 8 packets:

```bash
sudo ./stream8 16 8
```

```
=== stage 2: 8 PL ramps -> S2MM ch1..8, rings of 128 BDs, interrupts through UIO ===
period 16 (160 ns per sample, 200 MB/s in all), 2000 packets of 2048 bytes per channel, coalescing 8: ramps alone 163840 us
ch1: 2000/2000 packets, done at 163877 us, 250 interrupts (up to 8 packets each), bad 0, TUSER jumps 0, gaps 0, last sample 1023999, ramp overflow 0
...
ch8: 2000/2000 packets, done at 163982 us, 250 interrupts (up to 9 packets each), bad 0, TUSER jumps 0, gaps 0, last sample 1023999, ramp overflow 0
total: 16000 packets, 32768000 bytes in 163982 us = 200 MB/s, dropped by S2MM 0, error interrupts 0
CPU: 26062 us of 163982 us (15.9 %), 500 wake-ups, 250 voluntary context switches
PASS
```

The interrupt counters confirm it, 250 per channel:

```bash
grep s2mm /proc/interrupts
```

```
 73:        250          0          0          0     GICv2 136 Level     s2mm_ch1
 74:        250          0          0          0     GICv2 137 Level     s2mm_ch2
 75:        250          0          0          0     GICv2 138 Level     s2mm_ch3
 76:        250          0          0          0     GICv2 139 Level     s2mm_ch4
 77:        250          0          0          0     GICv2 140 Level     s2mm_ch5
 78:        250          0          0          0     GICv2 141 Level     s2mm_ch6
 79:        250          0          0          0     GICv2 142 Level     s2mm_ch7
 80:        250          0          0          0     GICv2 143 Level     s2mm_ch8
```

These are the results I measured on the KR260:

| Test                                      | Result                                                                       |
| ----------------------------------------- | ---------------------------------------------------------------------------- |
| `ramp_test`                               | 8/8 packets in 4102 µs, every sample correct                                 |
| `stream8 16 8` (200 MB/s, coalescing 8)   | 8 × 2000 packets, 250 interrupts per channel, 0 dropped, **CPU 15.9 %**      |
| `stream8 16 0` (polling, no interrupts)   | Correct, but CPU 100 %                                                       |
| `stream8 8` (400 MB/s offered)            | Samples lost, as expected: the S2MM path sustains about 381 MB/s             |

Interrupt coalescing makes the difference: with 8 packets per interrupt, the CPU wakes up 500
times in 164 ms to move 32 MB, and spends less than a sixth of its time doing it.

### Lessons learned

- **Check the non-default parameters of the AXI4-Stream Switch** after every change to the block
  design. A wrong `TDEST` range drops channels without any warning.
- **Keep the block design rebuildable from git.** With Hog, a clean clone must give the same
  project. Two details made that work: the compile order must stay automatic, or Vivado saves the
  HDL module references (the ramps) in a form it cannot rebuild; and the switch needs `HAS_TLAST`
  set explicitly, because a recreated project applies "arbitrate on TLAST" before the switch
  knows that its inputs have `TLAST`.
- **No `bootgen` step is needed.** `xmutil` loads the `.bit` (or the `.bin` written with
  `-bin_file`) renamed to `.bit.bin`.
- **Line endings matter.** A shell script cloned on Windows with CRLF fails on the board. The
  repository forces LF for the files that go to the KR260.

### What's next

The ramps can be replaced by real sources, such as ADCs on the PMOD connectors. The lab in the
repository also proposes four tasks, to measure the cost of an interrupt, the bandwidth limit
and the margin of the descriptor rings, and an optional challenge: making the packet size a
run-time parameter.

---

## Schematics

| Image                              | File                                            |
| ---------------------------------- | ----------------------------------------------- |
| Block design                       | `docs/images/02_BlockDesign.png`                |
| Switch configuration               | `docs/image/KR260_MCDMA_Lab/1797571814743.png`  |
| Implemented design and utilization | `docs/image/KR260_MCDMA_Lab/1797572785941.png`  |

## Code

GitHub repository: https://github.com/fabioc9675/KR260_MultichannelDma_prj

## Credits

Fabián Castaño. Lab format inspired by the ICTP Multidisciplinary Laboratory (MLab) courses.
