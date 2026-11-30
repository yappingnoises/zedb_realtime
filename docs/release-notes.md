# Release notes

**Status:** current · **Audience:** everyone

Measured results and change sets for the Zedboard image-processing SoC, in
reverse chronological order.

## Unreleased — webcam frame replay through the Laplacian

- **Branch:** `board/zed-microblaze_axi_webcam_replay`
- **Scope:** drive the streaming Laplacian from a real (host-captured) frame
  stored in an on-chip ROM, so the camera → filter → frame buffer → VGA path is
  built, simulated and displayed with no camera attached
- **Status:** unit and board-level simulation green; synthesis and bitstream
  generation clean

### What changed

- **RTL — replay source:** new `webcam_replay_source` holds a 256 × 256 frame in
  a 16 384-word ROM (four pixels per 32-bit word), replays it through
  `in_valid` / `in_ready` / `in_eol` / `in_eof`, paces at `PIXEL_DIV` clocks per
  pixel, and repeats with a `FRAME_GAP` vertical blank.
- **RTL — filter rewrite:** `stream_laplacian_top` now has a proper
  `in_ready` handshake, emits the full `W × H` frame (last row and column
  included, edges replicated), writes frame-buffer words at
  `4 × (row × W + col)`, and keeps exactly one Wishbone write outstanding so no
  filtered pixel is dropped. This fixes five real bugs (see the design log).
- **Top level:** `SOC_top` instantiates the replay source and connects it to
  `u_stream`; control-word bit 0 arms both.
- **Tooling:** `scripts/webcam_capture.py` captures a V4L2 frame (or an image /
  video / test pattern), centre-crops and resizes to 256 × 256 grayscale, and
  writes `webcam_source.mem` plus the `cameraman.mem` preload.
  `scripts/frame_formats.py` holds the two packing formats;
  `scripts/image_to_mem.py` now writes the framebuffer as one pixel per word.
  `./scripts/build.sh webcam [source]` runs capture + synth + impl.
- **Data:** `cameraman.mem` regenerated in the one-pixel-per-word format; new
  `webcam_source.mem` with the same frame packed four pixels per word.
- **Tests:** new `tb_webcam_replay_source` and `scripts/test_webcam.sh`;
  `tb_stream_laplacian` now checks the full-frame count, all delimiters and every
  frame-buffer write; `tb_soc` requires a completed filtered frame.

### Verification

- `./scripts/test_stream.sh`: `PASSED! 64 pixels, 8 rows, 1 EOF, all written to
  the frame buffer`.
- `./scripts/test_webcam.sh`: `PASSED! 7 frames, gap=35 clocks, byte
  order/delimiters OK`.
- `./scripts/test_ram.sh`: `wb_ram tests passed`.
- `tb_soc` (XSim, 20 ms): `PASS: hsync_edges=1252 vsync_edges=6
  nonzero_pixel_clocks=8424 done_pulses=4` — four complete filtered frames
  streamed to the display.
- Vivado 2025.2 `synth_design` + `write_bitstream`: 0 errors, 0 critical
  warnings.

See [Webcam replay](webcam-replay.md) for the workflow and
[Design log](design-log.md#webcam-replay-source) for the decision.

## Unreleased — real-time streaming Laplacian → VGA

- **Branch:** `board/zed-microblaze_axi_cam`
- **Scope:** replace the in-place Wishbone Laplacian pass with a streaming
  filter that writes the filtered frame into the framebuffer for the VGA master
- **Status:** unit and board-level simulation green; synthesis and bitstream
  generation clean

### What changed

- **RTL:** new `stream_laplacian_top` — three line buffers, a 3 × 3 sliding
  window, one filtered output pixel per clock, and a Wishbone frame write at
  `RAM_BASE + row × IMG_WIDTH + col`. `SOC_top` instantiates it as arbiter
  master 1 in place of `wb_laplacian_top`.
- **Control:** the existing control-word bit 0 (`lstart_q`) arms the stream and
  the top-level `done` output is the `out_eof_stream` pulse.
- **Simulation:** `tb_stream_laplacian` added (Icarus Verilog);
  `scripts/sim_soc.sh` now compiles the streaming module instead of the in-place
  FSM chain.

### Verification

- `tb_stream_laplacian`: PASS — `W × (H − 1)` output pixels, a single EOF, row
  delimiters, and the expected saturated impulse response.
- `tb_soc` (XSim): `PASS: CPU wrote control word 0x00010001 at t=755000`;
  `PASS: hsync_edges=1252 vsync_edges=6 nonzero_pixel_clocks=65536`.
- Vivado 2025.2 `synth_design` and `write_bitstream`: 0 errors, 0 critical
  warnings.

## v1.0 — Zedboard port and MicroBlaze V integration

- **Release scope:** framebuffer + VGA milestone on the Digilent Zedboard
  (Zynq-7020, part `xc7z020clg484-1`)
- **Branch:** `board/zed-microblaze-axi`
- **Date:** 2026-11-25 (implementation); docs phase 2026-11-26
- **Toolchain:** AMD Vivado 2025.2 (build 6299465)

### Summary

The design was ported from the Nexys4 DDR / Artix-7 substrate with the classic
NEORV32 core to the Zedboard with the AMD **MicroBlaze V** RISC-V core and an
AXI4-based CPU path, and rebuilt as a framebuffer + VGA demo.

### What changed

- **CPU:** `xilinx.com:ip:microblaze_riscv:1.0` replaces the classic
  `microblaze` core. The MicroBlaze V is configured with AXI4 data and
  instruction masters (`C_D_AXI=1`, `C_I_AXI=1`), LMBs disabled
  (`C_D_LMB=0`, `C_I_LMB=0`), 32-bit AXI data/address widths, no caches/MMU, and
  little-endian (`C_ENDIANNESS=0`) to match RV32I word order.
- **Bus fabric:** MicroBlaze V AXI4 master → hand-written AXI4-Lite-to-Wishbone
  bridge FSM → Wishbone master-0 → 3-way round-robin Wishbone arbiter → shared
  RAM. Instruction fetch uses a dedicated AXI4-Lite instruction slave
  (`axi4_lite_instr_slave`).
- **Memory map:** frame buffer at `0x0000_0000` (256 × 256 × 32-bit words, the
  whole 256 KiB RAM); control word at `0x0004_0000`, decoded locally in the bridge
  so it never aliases a pixel. VGA enable is bit 16.
- **Firmware:** five-instruction RV32I demo (`firmware/firmware.S`) writing
  `0x0001_0000` to the control word, then parking.

### Verification

- Simulation (`RevisionControl/Sources/Simulation/tb_soc.sv`): `PASS: CPU wrote
  control word 0x00010000 at t=715000`; `PASS: hsync_edges=1252 vsync_edges=6
  nonzero_pixel_clocks=2048`.
- Synthesis / implementation: 0 errors, 0 critical warnings; WNS `+0.534 ns`,
  WHS `+0.044 ns`; 2,239 LUTs, 1,570 FFs, 81/140 Block RAM tiles, 1 MMCM;
  0.271 W on-chip power.

See [Build and revision control](build.md) and [Design log](design-log.md).

## Earlier releases

### Orphaned video-path module cleanup

- **Scope:** removal of video-path modules orphaned by the architecture move
  (UART frame sync, streaming Laplacian, line buffer).
- **Branch:** `cleanup/remove-orphaned-vga-stream-modules`
- **Result:** no functional change; synthesis re-run clean (0 errors, 0 critical
  warnings).

These releases predate the Zedboard port and are retained here for history.

## Release numbering

Releases are tagged on the working branch; `main` is kept untouched while the
migration completes. See [Contributing](contributing.md) for the process.
