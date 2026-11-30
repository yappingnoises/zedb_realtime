# Zedboard Image-Processing SoC

An FPGA image-processing platform built around a shared frame buffer. A
RISC-V soft CPU, a hardware Laplacian filter, and a VGA scan-out engine all
operate on the same 256 × 256 grayscale image, arbitrated over a single
Wishbone memory.

The project started as a Nexys4 DDR / NEORV32 design and has been ported to
the **Digilent Zedboard (Zynq-7020)** with the **AMD MicroBlaze V** RISC-V
core. The current milestone — a deterministic image displayed over VGA — runs
in simulation and builds a timing-clean bitstream.

```
┌────────────────┐   ┌────────────────┐   ┌────────────────┐
│  MicroBlaze V  │   │   Laplacian    │   │  VGA scan-out  │
│   (RV32I)      │   │   3 × 3 filter │   │   640×480@60   │
└───────┬────────┘   └───────┬────────┘   └───────┬────────┘
        │ AXI4-Lite          │ Wishbone           │ Wishbone
        ▼                    ▼                    ▼
┌───────────────────────────────────────────────────────────┐
│            3-way Wishbone arbiter + 256 KiB RAM           │
│                  (one 32-bit word per pixel)              │
└───────────────────────────────────────────────────────────┘
```

## What it demonstrates

- **CPU as a bus master.** MicroBlaze V boots RV32I firmware from a dedicated
  instruction memory and controls the rest of the system through a
  hand-written AXI4-Lite → Wishbone bridge.
- **Hardware acceleration.** A streaming 3 × 3 Laplacian filter consumes a
  pixel stream, filters at one pixel per clock, and writes the filtered frame
  back into the frame buffer — no CPU involvement per pixel.
- **Real image data.** A host-captured webcam frame is replayed from on-chip
  ROM through the filter into the display, so the camera path can be built and
  shown before the physical camera is attached.
- **Deterministic video.** An OpenCores VGA core is turned into a Wishbone
  master and scans the frame buffer out at 640 × 480 @ 60 Hz.
- **Reproducible FPGA flow.** The Vivado project is recreated from Tcl and
  RTL; no binary project file is version controlled.

## Quick start

Prerequisites: Vivado 2025.2, and (optionally) Icarus Verilog and a RISC-V
toolchain for the checks below.

```bash
git clone <this-repo> && cd Top

./scripts/test_ram.sh          # fast RTL smoke test (Icarus)
./scripts/test_stream.sh       # streaming filter unit test (Icarus)
./scripts/test_webcam.sh       # webcam replay source unit test (Icarus)
./scripts/build.sh synth       # recreate project + synthesize
./scripts/build.sh impl        # place, route, write bitstream
./scripts/build.sh image photo.png   # build a bitstream that shows a specific image
./scripts/build.sh webcam      # capture a webcam frame, filter it live on the board
```

The bitstream appears at `build/SOC_top.bit`. To display a specific 256 × 256
grayscale image, pass it to `./scripts/build.sh image` — it packs the image
into the frame buffer and rebuilds. `./scripts/build.sh webcam` instead captures
a frame from `/dev/video0`, stores it in the on-chip replay ROM, and streams the
hardware-filtered result to the display. Details, prerequisites, and board
programming steps are in **[Getting started](docs/getting-started.md)**; the
webcam route is in **[Webcam replay](docs/webcam-replay.md)**.

## Technical snapshot

| Item | Value |
| --- | --- |
| Board / device | Digilent Zedboard, `xc7z020clg484-1` |
| CPU | AMD MicroBlaze V (`microblaze_riscv:1.0`), RV32I, no caches |
| CPU bus | AXI4-Lite, bridged to Wishbone |
| Image | 256 × 256, 8-bit grayscale, one 32-bit word per pixel |
| Frame buffer | 64K × 32-bit (256 KiB), the entire data RAM |
| Video | 640 × 480 @ 60 Hz, 25 MHz pixel clock |
| Timing | WNS +0.534 ns, WHS +0.044 ns, 0 failing endpoints |
| Resources | 2,239 LUTs (4.2 %), 1,570 FFs, 81/140 BRAM tiles |

Reasons behind each choice, cycle-level behaviour, and the full pin map live in
the engineering documentation.

## Repository layout

```text
RevisionControl/   Version-controlled design sources and project-rebuild Tcl
  Sources/RTL/       SystemVerilog/Verilog design
  Sources/Simulation/ Testbenches
  Sources/Constraints/ Zedboard pin and clock constraints
  Sources/Data/      Frame-buffer image and firmware memory image
  Sources/IP/        MicroBlaze V IP configuration (Tcl)
  Scripts/           Project recreation and settings Tcl
scripts/           Build, firmware, and simulation helper scripts
firmware/          MicroBlaze V demo firmware (RISC-V assembly)
docs/              Engineering documentation
build/             Generated bitstream and reports (git-ignored)
```

## Documentation

| If you want to… | Read |
| --- | --- |
| Build and run the project | [Getting started](docs/getting-started.md) |
| Understand how the system works | [Architecture](docs/architecture.md) |
| Stream a captured webcam frame through the filter | [Webcam replay](docs/webcam-replay.md) |
| See the board pinout and wiring | [Hardware](docs/hardware.md) |
| Work on the CPU side | [Firmware](docs/firmware.md) |
| Run or extend the testbenches | [Simulation](docs/simulation.md) |
| Understand the build and version control | [Build and revision control](docs/build.md) |
| Know why a decision was made | [Design log](docs/design-log.md) |
| See what comes next | [Roadmap](docs/roadmap.md) |
| Check what changed | [Release notes](docs/release-notes.md) |
| Contribute or propose changes | [Contributing](docs/contributing.md) |

The full index is at **[docs/README.md](docs/README.md)**.

## Project status

The Zedboard port is **functionally complete for the current milestone**:
simulation boots the firmware, enables scan-out, and produces video timing;
implementation closes timing and generates a bitstream. The real-time path
streams a filtered frame into the frame buffer for the VGA master to display,
and on `board/zed-microblaze_axi_webcam_replay` it is driven by a captured
webcam frame rather than a static preload (verified in simulation). Physical
board validation of the VGA wiring and the camera module is still pending.

Remaining work — the Zynq PS USB-host camera path, a second frame buffer, and
PS UART/DDR integration — is tracked in the [roadmap](docs/roadmap.md).

## Third-party components

- **MicroBlaze V** — AMD/Xilinx soft CPU, generated through the Vivado IP
  catalog.
- **Enhanced VGA/LCD core** — © Richard Herveille, OpenCores, used under its
  permissive attribution license. The copyright headers are preserved.
