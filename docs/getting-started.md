# Getting started

**Status:** current · **Audience:** anyone building or running the project

This page takes you from a fresh clone to a bitstream and, optionally, to a
running board. It assumes no prior knowledge of the design; follow the links
for the reasoning behind each step.

## Prerequisites

| Tool | Version | Needed for |
| --- | --- | --- |
| [AMD Vivado](https://www.amd.com/en/products/software/vivado.html) | 2025.2 | Synthesis, implementation, bitstream, XSim |
| Icarus Verilog (`iverilog`, `vvp`) | 11 or newer | Fast RAM smoke test |
| RISC-V GCC (`riscv64-unknown-elf-*`) | any RV32I-capable build | Rebuilding `firmware.hex` (optional) |

Vivado must be on `PATH`. If you use a version other than 2025.2, see
[Upgrading Vivado](build.md#upgrading-vivado).

The checked-in `RevisionControl/Sources/Data/firmware.hex` means the hardware
build **does not** require a RISC-V compiler.

## Build the bitstream

From the repository root:

```bash
./scripts/build.sh synth     # recreate project (if needed), synthesize, write reports
./scripts/build.sh impl      # additionally place, route, and write the bitstream
```

Expected result:

```text
build/SOC_top.bit
build/reports/timing_summary_routed.rpt
build/reports/drc_routed.rpt
build/reports/power_routed.rpt
build/reports/utilization_placed.rpt
```

A first run takes a few minutes; later runs reuse the project and its generated
runs in the repository root (`Top.runs/`, git-ignored). The Vivado project file
itself is not required to reproduce the design — see
[Build and revision control](build.md#recreating-the-project).

### Build from an image (plug and play)

The frame-buffer contents are an image. To display a specific 256 × 256
grayscale image:

```bash
./scripts/build.sh image /path/to/your-image.png
```

The script packs the image into `RevisionControl/Sources/Data/cameraman.mem`
(one pixel per 32-bit word, replicated across the byte lanes) and runs the full
synthesis + implementation flow, producing `build/SOC_top.bit` with that image
in the frame buffer.

### Build with a webcam frame (replay)

To capture a frame from a USB webcam (or a still image) and have the hardware
Laplacian filter it live on the board:

```bash
./scripts/build.sh webcam               # capture /dev/video0
./scripts/build.sh webcam photo.jpg     # or use a still image
```

The capture step writes both memory images: `webcam_source.mem` (the packed
replay ROM) and `cameraman.mem` (the frame-buffer preload). After programming,
the display shows the captured frame and then the filtered frame as the replay
stream overwrites it. Live capture needs `ffmpeg`; a still image only needs
Pillow. See [Webcam replay](webcam-replay.md).

### Verifying the result

```bash
grep -A2 "Design Timing Summary" build/reports/timing_summary_routed.rpt
grep -A2 "Slice LUTs"            build/reports/utilization_placed.rpt
grep -A2 "Total On-Chip Power"    build/reports/power_routed.rpt
```

The design is timing-clean when `WNS` and `WHS` are non-negative and the
failing-endpoint counts are zero. See [Build and revision control](build.md)
for what each report means.

## Run the simulation

The RTL smoke test needs a generated MicroBlaze V simulation netlist, so run a
synthesis first on a clean checkout:

```bash
./scripts/build.sh synth
./scripts/sim_soc.sh
```

Expected tail:

```text
PASS: CPU wrote control word 0x00010001 at t=755000
PASS: hsync_edges=1252 vsync_edges=6 nonzero_pixel_clocks=65536
```

The full run takes several minutes because it simulates 20 ms of video
(about two VGA frames). See [Simulation](simulation.md) for what is checked.

The fast RAM check does not need Vivado:

```bash
./scripts/test_ram.sh
# wb_ram tests passed

./scripts/test_stream.sh
# tb_stream_laplacian: PASSED! 64 pixels, 8 rows, 1 EOF, all written to the frame buffer

./scripts/test_webcam.sh
# tb_webcam_replay_source: PASSED! ... byte order/delimiters OK
```

## Program the board

With a bitstream already generated (`./scripts/build.sh image <your-image.png>`):

1. Connect the Zedboard over JTAG and power it on.
2. In Vivado, open **Hardware Manager** and *Open Target → Auto Connect*.
3. Select **Program Device** and choose `build/SOC_top.bit`.
4. Connect a VGA monitor to the board's VGA wiring (see
   [Hardware](hardware.md#vga-output)).
5. Press **BTNC** (reset). The CPU enables scan-out shortly after reset; the
   pre-loaded image should appear.

`done` (LD0) lights when the streaming Laplacian completes a filtered frame.
Firmware arms the datapath at boot by writing `0x0001_0001` (VGA enable plus
Laplacian start); the replay source then streams frames continuously. The filter
writes the filtered frame back into the frame buffer, which the VGA master
displays; press **BTNC** to reset the pipeline (the frame buffer keeps its last
contents; reprogram the bitstream to restore the preloaded image).

> The Pmod UART is optional. The demo does not print anything, and the Zedboard
> USB-UART is not connected to the FPGA fabric — see
> [Hardware](hardware.md#uart).

## Rebuilding the firmware (optional)

Only needed if you change `firmware/firmware.S`:

```bash
./scripts/build_firmware.sh
```

This writes `RevisionControl/Sources/Data/firmware.hex`, which the next
hardware build picks up automatically.

## Troubleshooting

| Symptom | Likely cause |
| --- | --- |
| `vivado: command not found` | Source the Vivado settings script or add its `bin/` to `PATH` |
| `microblaze_v_0_sim_netlist.v is missing` | Run `./scripts/build.sh synth` first |
| Synthesis fails with a missing IP | The project is half-created; delete `Top.xpr`, `Top.srcs/`, `Top.gen/`, `Top.runs/` and rebuild |
| VGA is black on hardware | Check the VGA wiring, monitor mode (640×480 @ 60 Hz), and that reset was pressed |
| `REQP-1839` warnings | Expected RAM methodology warnings; see [Build and revision control](build.md#known-warnings) |

For a deeper fault-finding flow, see the [Design log](design-log.md).
