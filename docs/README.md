# Documentation

**Status:** current · **Audience:** everyone

Engineering documentation for the Zedboard image-processing SoC: a MicroBlaze V
RISC-V soft CPU, a hardware 3 × 3 Laplacian filter, and a VGA scan-out engine,
all sharing one 256 KiB frame-buffer RAM.

Each page states its audience and status at the top so you can pick the right
entry point.

## Start here

| Page | Audience | What it covers |
| --- | --- | --- |
| [Getting started](getting-started.md) | Anyone | Prerequisites, first build, first simulation, programming the board |
| [Architecture](architecture.md) | Hardware and firmware engineers | System structure, bus fabric, clocking, VGA and Laplacian engines, register map |
| [Webcam replay](webcam-replay.md) | Hardware and software engineers, lab users | Host-captured frame → replay source → Laplacian → VGA, capture tooling, frame formats |
| [Hardware](hardware.md) | Hardware engineers, lab users | Zedboard pinout, clocking, VGA DAC, Pmod UART, bring-up checklist |
| [Firmware](firmware.md) | Software engineers | RV32I firmware, memory map, image format, toolchain |
| [Simulation](simulation.md) | Verification engineers | Testbenches, assertions, how to read the traces |
| [Build and revision control](build.md) | Maintainers, CI | Source-of-truth layout, project recreation, reports, version-control rules |
| [Design log](design-log.md) | Anyone reviewing decisions | Alternatives considered, rationale, and the bugs found along the way |
| [Roadmap](roadmap.md) | Contributors, reviewers | Deferred work and the reasoning for deferring it |
| [Release notes](release-notes.md) | Everyone | What changed, with measured results |
| [Contributing](contributing.md) | Contributors | Conventions, code style, review checklist |

## Documentation conventions

- **Status** values: *current* (matches the code), *planned* (forward-looking),
  *historical* (kept for context, may describe superseded hardware).
- Every technical claim should be traceable to a file in
  `RevisionControl/Sources/` or to a command in `scripts/`.
- Measured numbers include the tool version and the exact report they came
  from when the value is not obvious.
- Diagrams use [Mermaid](https://mermaid.js.org/) so they render on GitHub and
  in most markdown viewers.
- Cross-references use relative links so the docs work from a clone.

## Where each fact lives

| Question | Page |
| --- | --- |
| Which pin is `vga_hsync`? | [Hardware](hardware.md#pin-assignment) |
| What is at address `0x0004_0000`? | [Architecture](architecture.md#memory-map) |
| How do I turn VGA on from firmware? | [Firmware](firmware.md#enabling-video) |
| How do I display a webcam frame without a camera? | [Webcam replay](webcam-replay.md#capturing-a-frame) |
| Why is the CPU a `microblaze_riscv` and not a `microblaze`? | [Design log](design-log.md#cpu-selection) |
| How do I regenerate the Vivado project? | [Build and revision control](build.md#recreating-the-project) |
| What does `PASS: hsync_edges=…` mean? | [Simulation](simulation.md#board-level-smoke-test) |
| What changed recently? | [Release notes](release-notes.md) |

## Third-party sources

| Component | Origin | License terms |
| --- | --- | --- |
| MicroBlaze V | AMD/Xilinx Vivado IP catalog | Generated under the Vivado license; configuration is in `RevisionControl/Sources/IP/` |
| Enhanced VGA/LCD core | Richard Herveille, OpenCores | Permissive; original copyright headers must be preserved |
| Wishbone arbiter / RAM | OpenCores / in-house | See source headers |
