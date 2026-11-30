# Build and revision control

**Status:** current · **Audience:** maintainers, CI, anyone who wants to build

This page documents how the Zedboard image-processing SoC is built, validated,
and rebuilt from source. It supersedes the earlier Nexys4-DDR build tutorial and
describes the current flow driven by the scripts in this repository.

Related pages: [Getting started](getting-started.md) for a first build,
[Simulation](simulation.md) for the testbenches, [Architecture](architecture.md)
for the design being built.

## Prerequisites

| Tool | Version | Needed for |
| --- | --- | --- |
| [AMD Vivado](https://www.amd.com/en/products/software/vivado.html) | 2025.2 | Synthesis, implementation, bitstream, XSim |
| Icarus Verilog (`iverilog`, `vvp`) | 11 or newer | Fast RAM smoke test |
| RISC-V GCC (`riscv64-unknown-elf-*`) | RV32I-capable build | Rebuilding `firmware.hex` (optional for the hardware build) |

Vivado must be on `PATH`. If you use a version other than 2025.2, see
[Upgrading Vivado](#upgrading-vivado).

The checked-in `RevisionControl/Sources/Data/firmware.hex` means the hardware
build does not require a RISC-V compiler.

## Build the bitstream

From the repository root:

```bash
./scripts/build.sh synth     # recreate project (if needed), synthesize, write reports
./scripts/build.sh impl      # additionally place, route, and write the bitstream
```

Expected results:

```text
build/SOC_top.bit
build/reports/synth_timing.rpt
build/reports/synth_drc.rpt
build/reports/synth_power.rpt
build/reports/synth_utilization.rpt
```

and, after `impl`:

```text
build/SOC_top.bit
build/reports/timing_summary_routed.rpt
build/reports/drc_routed.rpt
build/reports/power_routed.rpt
build/reports/utilization_placed.rpt
```

A first run takes a few minutes; later runs reuse the generated project and its
run directories in the repository root (`Top.runs/`). The Vivado project file
itself is not required to reproduce the design — see
[Recreating the project](#recreating-the-project).

### Building with a specific image

The frame buffer is memory, and memory is initialized from an image file. To
build a bitstream that displays a specific 256 × 256 grayscale image:

```bash
./scripts/build.sh image /path/to/your-image.png
```

This converts the image into the frame-buffer initialization file
(`RevisionControl/Sources/Data/cameraman.mem`) and then runs the complete
synthesis + implementation flow, writing `build/SOC_top.bit` with that image
pre-loaded into the frame buffer.

### Building with a webcam frame

`./scripts/build.sh webcam [source]` captures one frame (from `/dev/video0` by
default, or from an image/video path) and builds a bitstream whose replay
source streams it through the Laplacian filter. It writes two memory images:

| File | Format | Consumer |
| --- | --- | --- |
| `webcam_source.mem` | 4 pixels per 32-bit word | `webcam_replay_source` ROM |
| `cameraman.mem` | 1 pixel per 32-bit word | frame-buffer preload |

Live capture requires `ffmpeg` and a V4L2 device; a still image only needs
Pillow. See [Webcam replay](webcam-replay.md) for the full workflow and
[Getting started](getting-started.md#build-the-bitstream) for the full
walkthrough.

### Verifying the result

```bash
grep -A2 "Design Timing Summary" build/reports/timing_summary_routed.rpt
grep -A2 "Slice LUTs"            build/reports/utilization_placed.rpt
grep -A2 "Total On-Chip Power"   build/reports/power_routed.rpt
```

The design is timing-clean when `WNS` and `WHS` are non-negative and the
failing-endpoint counts are zero.

## Recreating the project

The source of truth for the design is the `RevisionControl/` directory, produced
by AMD's *vivado-revision-control* workflow:

```text
RevisionControl/
  Sources/
    RTL/            design sources (incl. the AXI4-Lite bridge, arbiter, RAM, VGA wrapper)
    Constraints/   zedboard.xdc
    Data/           cameraman.mem, firmware.hex
    IP/             microblaze_v_0.tcl (MicroBlaze V, microblaze_riscv:1.0)
    Simulation/     testbenches
  Scripts/
    project_settings.tcl
    build.tcl
  README.md
  .gitignore
```

To rebuild from scratch on a clean checkout:

```bash
vivado -mode batch -source scripts/vivado_flow.tcl -tclargs synth
vivado -mode batch -source scripts/vivado_flow.tcl -tclargs impl
```

`scripts/vivado_flow.tcl` creates the project from `RevisionControl/Scripts/build.tcl`
when `Top.xpr` is absent, then runs synthesis and (for `impl`) implementation and
writes the bitstream to `build/SOC_top.bit`. When a `Top.xpr` is present it is
opened instead; the repository currently tracks the live project file alongside
this export.

> **Note:** a fresh clone cannot run the MicroBlaze V simulation netlist until
> synthesis has run once (see [Simulation](simulation.md#simulation-prerequisites)).

## Reports

| Report | Content | Where |
| --- | --- | --- |
| Synthesis timing | Endpoints and worst paths before placement | `build/reports/synth_timing.rpt` |
| DRC (synthesis) | Design-rule violations from synthesis | `build/reports/synth_drc.rpt` |
| Power (synthesis) | Static power estimate | `build/reports/synth_power.rpt` |
| Utilization (synthesis) | LUT/FF/BRAM/MMCM usage before placement | `build/reports/synth_utilization.rpt` |
| Timing (routed) | Sign-off timing after place & route | `build/reports/timing_summary_routed.rpt` |
| DRC (routed) | Sign-off design-rule check after implementation | `build/reports/drc_routed.rpt` |
| Power (routed) | Routed power estimate | `build/reports/power_routed.rpt` |
| Utilization (placed) | Placed resource usage | `build/reports/utilization_placed.rpt` |

## Known warnings

- **REQP-1839** (20 occurrences): RAM asynchronous-control methodology warnings.
  Expected for this design; not critical. See the design log for context.
- The synthesis log contains hundreds of benign messages (mostly IP
  blackbox/unconnected-port information). No errors or critical warnings remain.

## Upgrading Vivado

Vivado 2025.2 is the supported version. If you use another version:

1. Source the new Vivado settings script and confirm `vivado -version`.
2. Re-run `./scripts/build.sh synth` and `./scripts/build.sh impl`.
3. Re-run the simulation (`./scripts/sim_soc.sh`) against the regenerated
   MicroBlaze V simulation netlist.
4. Update the toolchain version recorded in the docs and release notes.

## Troubleshooting

| Symptom | Likely cause / fix |
| --- | --- |
| `vivado: command not found` | Source the Vivado settings script or add its `bin/` to `PATH`. |
| `microblaze_v_0_sim_netlist.v is missing` | Run `./scripts/build.sh synth` first. |
| Synthesis fails with a missing IP | The project is half-created; delete `Top.xpr`, `Top.srcs/`, `Top.gen/`, `Top.runs/` and rebuild. |
| `REQP-1839` warnings | Expected RAM methodology warnings; see [Known warnings](#known-warnings). |
| Implementation or bitstream fails | Check `build/reports/`; the flow writes reports at each step. |

For a deeper fault-finding flow, see the [Design log](design-log.md).
