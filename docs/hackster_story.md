# Hackster.io story: draft

Draft of the project page on Hackster.io, one section per field of the Hackster project editor.
Copy each part into its field. Images are linked from this folder: upload them in the editor
where each `![...]` appears.

---

## Project name

8-Channel Data Capture on the Kria KR260 with the AXI MCDMA

## Elevator pitch

Eight PL data sources, one multichannel DMA, eight buffers in DDR, and a user-space C program
that keeps them flowing at 200 MB/s, with no kernel driver.

## Cover image

`docs/images/01_kr260_setup.png`

## Difficulty, type and time

| Field      | Value                                    |
| ---------- | ---------------------------------------- |
| Difficulty | Advanced                                 |
| Type       | Full instructions provided (tutorial)    |
| Time       | 4 hours (about 1 hour with the prebuilt bitstream) |

## Tags

`kria`, `kr260`, `zynq ultrascale+`, `fpga`, `dma`, `axi`, `vhdl`, `petalinux`, `data acquisition`,
`uio`

---

## Things used in this project

### Hardware components

| Component                                   | Quantity |
| ------------------------------------------- | -------- |
| AMD Kria KR260 Robotics Starter Kit         | 1        |
| microSD card with the PetaLinux 2022.2 image for the KR260 | 1 |
| Ethernet cable                              | 1        |

### Software apps and online services

| Software                                   | Use                                              |
| ------------------------------------------ | ------------------------------------------------ |
| AMD Vivado Design Suite 2022.2             | Block design, synthesis and bitstream            |
| AMD PetaLinux 2022.2 (KR260 starter kit image) | Linux on the board, with XRT and `xmutil`    |
| Hog (HDL on git)                           | Recreates the Vivado project from git with one command |
| Git for Windows (Git Bash)                 | Shell on the PC                                  |

---

## Story

### Why

A data acquisition system rarely has a single source. ADCs, detectors and sensors produce samples
continuously, and the processor should not copy every one of them: a DMA engine writes them to
memory and the software only looks at the result. With several sources, one DMA per source
quickly wastes logic and interrupts.

The **AXI MCDMA** (*Multichannel DMA*) solves this with a single IP core that serves up to 16
channels, each with its own list of buffers and its own interrupt. This project builds a complete
eight-channel capture system on the **Kria KR260** and drives it from a plain C program in Linux
user space. There is no kernel driver to write: a device tree overlay, UIO and XRT are enough.

### What you will build

- **Eight ramp generators** in the programmable logic (PL), written in VHDL, play the role of
  eight ADCs. Each one produces a sample every P clock cycles and groups the samples in 2 KB
  packets. Because the value is a ramp (0, 1, 2, …), the software can check in DDR that no sample
  was lost, duplicated or corrupted.
- **Eight packet FIFOs** and an **AXI4-Stream switch** merge the eight streams into one.
- The **AXI MCDMA** (S2MM, 8 channels, scatter-gather) writes each packet to the buffer of its
  channel in DDR and raises the interrupt of that channel.
- A **C program** in user space programs the MCDMA, keeps eight rings of 128 descriptors
  running, waits for the eight interrupts, and checks every sample.

![Block design](images/02_BlockDesign.png)

*The complete block design: eight ramps (left), FIFOs, the 8:1 switch, the MCDMA and the Zynq
UltraScale+ processing system.*

### The data path

```
 axis_ramp x8 ──▶ FIFO 2048 (packet mode) x8 ──▶ AXIS switch 8:1 ──▶ AXI MCDMA S2MM ──▶ HP0 ──▶ DDR
      ▲                                           (TDEST, TLAST)      8 channels, SG        │
      │ ramp_gpio: enables + period                                    s2mm_ch1..8_introut ──▶ GIC
```

Each ramp tags its packets on the AXI4-Stream sideband: `TDEST` = channel − 1 selects the MCDMA
channel, `TID` is the channel and `TUSER` the packet number. The 32-bit sample carries the channel
in bits `[31:28]` and the sample counter in `[27:0]`.

Like a real ADC, the ramp **does not wait**: if its output is busy when a sample is due, the
sample is lost and an overflow counter goes up. That makes the bandwidth limit visible instead
of hiding it behind back-pressure.

Two details of the stream path matter more than they seem:

- **FIFOs in packet mode.** The switch only sees a packet once it is complete in its FIFO.
  Without this, a slow ramp would hold the switch until its `TLAST`, and the other seven would
  overflow.
- **The switch configuration.** With its default settings, the AXI4-Stream switch re-arbitrates
  on every word (half the throughput) and its output only accepts `TDEST` = 0, so the packets of
  channels 2 to 8 are **silently discarded**. Vivado reports no error: you only find out on the
  board. The switch must arbitrate on `TLAST` and accept `TDEST` 0 to 7.

![AXI4-Stream switch configuration](image/KR260_MCDMA_Lab/1797571814743.png)

*Switch settings: TLAST enabled, arbitrate on TLAST transfer, no limit on the number of
transfers.*

### Scatter-gather in a few lines

The MCDMA has no fixed destination address. Each channel follows a **ring of descriptors** in
DDR, 64 bytes each, prepared by the software. A descriptor holds the physical address of its
buffer and the address of the next descriptor; the DMA writes back the status, the number of
bytes and the sideband tags of the packet it stored.

Two registers per channel control the ring: `CURDESC`, where the DMA starts, and `TAILDESC`,
how far it may go. In continuous mode the program waits for completed descriptors, checks the
packet, clears the descriptor and moves `TAILDESC` forward, so the DMA always has free buffers
ahead. With **interrupt coalescing** set to 8, each channel interrupts once every 8 packets
instead of once per packet.

### Building the hardware with one command

The Vivado project is managed with **Hog**, so the repository only stores text sources: the
block design, the VHDL, the Tcl scripts and the project settings. One command in Git Bash
recreates the project and builds the bitstream and the XSA:

```bash
git clone --recurse-submodules https://github.com/fabioc9675/KR260_MultichannelDma_prj.git
cd KR260_MultichannelDma_prj
./Vivado/hog.sh WORKFLOW -recreate kr260_mcdma8
```

The build takes about 15 minutes and closes timing with about 1 ns of slack at 100 MHz. The
design uses less than 8 % of the K26 logic:

| Resource  | Used   | Available | %     |
| --------- | ------ | --------- | ----- |
| CLB LUTs  | 8 993  | 117 120   | 7.7   |
| Registers | 12 641 | 234 240   | 5.4   |
| URAM      | 8      | 64        | 12.5  |
| Block RAM | 2.5    | 144       | 1.7   |

![Implemented design and utilization](image/KR260_MCDMA_Lab/1797572785941.png)

If you prefer to learn the design block by block, the tutorial in the repository also builds
the whole block design by hand in the Vivado GUI, with a Tcl script that checks every setting.
And if you only want the software, the bitstream and the XSA are already in `Vivado/Products/`.

### Linux without a DMA driver

The kernel has a driver for the MCDMA (`xilinx_dma`), but it serves other kernel drivers, not
user programs. Here the MCDMA is deliberately described **without** its `compatible` string, and
three standard mechanisms do the job instead:

| Mechanism | What it gives the program |
| --------- | ------------------------- |
| **Device tree overlay** | Tells the kernel what is in the PL and which bitstream to load; `xmutil` applies both |
| **UIO** (`generic-uio`) | One `/dev/uioN` per node: `mmap()` gives the registers, `read()` waits for the interrupt |
| **XRT** (`zocl`) | Physically contiguous, uncached memory from the CMA, with its physical address for the descriptors |

The overlay describes the registers and one interrupt per channel:

```dts
mcdma@80010000 {
    compatible = "generic-uio";
    reg = <0x0 0x80010000 0x0 0x10000>;
};

/* One interrupt per S2MM channel: pl_ps_irq1[7:0] = GIC 136..143 = SPI 104..111, level high */
s2mm_ch1 { compatible = "generic-uio"; interrupt-parent = <&gic>; interrupts = <0 104 4>; };
```

and XRT provides the DMA memory in three calls:

```c
bo = xrtBOAlloc(dev, size, 0, 0); /* flags 0 = normal: CMA, mapped without CPU cache */
d->virt = xrtBOMap(bo);
d->phys = xrtBOAddress(bo);
```

The program waits for the eight channels at once with `poll()` on their eight UIO file
descriptors, so a single thread serves all of them.

### Loading the design on the KR260

The bitstream is loaded as a Kria app. The `.bit` that Vivado writes is accepted as it is: it only
needs the name that the overlay expects. On the PC:

```bash
BOARD=petalinux@192.168.1.100
scp -O Vivado/Products/kr260_mcdma8.bit $BOARD:~/kr260_mcdma8.bit.bin
scp -O Linux/overlay/kr260_mcdma8.dtsi Linux/overlay/shell.json Linux/overlay/uio_bind.sh $BOARD:~/
scp -O -r Linux/mcdma $BOARD:~/
```

On the board:

```bash
dtc -@ -I dts -O dtb -o kr260_mcdma8.dtbo kr260_mcdma8.dtsi
sudo mkdir -p /lib/firmware/xilinx/kr260_mcdma8
sudo cp kr260_mcdma8.bit.bin kr260_mcdma8.dtbo shell.json /lib/firmware/xilinx/kr260_mcdma8/
sudo xmutil unloadapp
sudo xmutil loadapp kr260_mcdma8
sudo sh ~/uio_bind.sh
cd ~/mcdma && make
```

### Results

**Stage 1**, one ramp by polling: 8 packets of 2 KB in 8 descriptors of channel 1, every sample
checked.

```
$ sudo ./ramp_test
=== stage 1: PL ramp -> S2MM ch1, polling ===
...
ch1: 8/8 packets in 4102 us (ramp alone 4096 us), bad 0, TUSER wrong 0, wrong channel 0, first sample 0, gaps 0, ramp overflow 0, dropped after the last BD 1
PASS
```

**Stage 2**, eight ramps in continuous mode with interrupts: rings of 128 descriptors, 2000
packets per channel, coalescing 8.

```
$ sudo ./stream8 16 8
=== stage 2: 8 PL ramps -> S2MM ch1..8, rings of 128 BDs, interrupts through UIO ===
period 16 (160 ns per sample, 200 MB/s in all), 2000 packets of 2048 bytes per channel, coalescing 8: ramps alone 163840 us
ch1: 2000/2000 packets, done at 163877 us, 250 interrupts (up to 8 packets each), bad 0, TUSER jumps 0, gaps 0, last sample 1023999, ramp overflow 0
...
ch8: 2000/2000 packets, done at 163982 us, 250 interrupts (up to 9 packets each), bad 0, TUSER jumps 0, gaps 0, last sample 1023999, ramp overflow 0
total: 16000 packets, 32768000 bytes in 163982 us = 200 MB/s, dropped by S2MM 0, error interrupts 0
CPU: 26062 us of 163982 us (15.9 %), 500 wake-ups, 250 voluntary context switches
PASS
```

| Test | Result |
| ---- | ------ |
| `ramp_test` | 8/8 packets in 4102 µs, every sample correct |
| `stream8 16 8` (200 MB/s, coalescing 8) | 8 × 2000 packets, 250 interrupts per channel, 0 dropped, **CPU 15.9 %** |
| `stream8 16 0` (polling, no interrupts) | Correct, but CPU 100 % |
| `stream8 8` (400 MB/s offered) | Samples lost as expected: the S2MM path sustains about 381 MB/s |

Interrupt coalescing is what makes the difference: with 8 packets per interrupt, the CPU wakes up
500 times in 164 ms to move 32 MB, and spends less than a sixth of its time doing it.

### Lessons learned

- **Check the non-default parameters of the AXI4-Stream switch** after every change to the
  block design. A wrong `TDEST` range drops channels without any warning.
- **Keep the block design rebuildable from git.** With Hog, a clean clone must give the same
  project. Two details made that work here: the compile order must stay in automatic mode, or
  Vivado saves the HDL module references (the ramps) in a form it cannot rebuild; and the switch
  needs `HAS_TLAST` set explicitly, because a recreated project applies "arbitrate on TLAST"
  before the switch knows its inputs have `TLAST`.
- **The Kria app loader accepts the plain `.bit`**, header included, renamed to `.bit.bin`. No
  `bootgen` step is needed.
- **Line endings matter.** A shell script cloned on Windows with CRLF fails on the board; the
  repository forces LF for the files that go to the board.

### What's next

Replace the ramps with real sources (an ADC on the PMOD connectors, for example), change the
packet size at run time, or add the MM2S direction to send data back to the PL. The tutorial in
the repository proposes the run-time packet size as its optional challenge, and four tasks to
measure the cost of an interrupt, the bandwidth limit and the margin of the descriptor rings.

### Full tutorial

The repository contains the complete step-by-step lab (both build paths, the overlay explained
line by line, tests, troubleshooting and exercises): `docs/KR260_MCDMA_Lab.md`.

---

## Schematics

| Image | File |
| ----- | ---- |
| Block design | `docs/images/02_BlockDesign.png` |
| Switch configuration | `docs/image/KR260_MCDMA_Lab/1797571814743.png` |
| Implemented design and utilization | `docs/image/KR260_MCDMA_Lab/1797572785941.png` |

## Code

GitHub repository: https://github.com/fabioc9675/KR260_MultichannelDma_prj

## Credits

Fabián Castaño. Lab format inspired by the ICTP Multidisciplinary Laboratory (MLab) courses.
