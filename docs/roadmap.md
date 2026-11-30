# Roadmap

**Status:** living · **Audience:** contributors, reviewers, future hires

This page lists the deferred work for the Zedboard image-processing SoC and why
it is deferred. The current milestone is complete for the framebuffer + VGA demo;
everything below is forward-looking.

## Deferred work

### Camera capture and real-time AXI4-Stream

The long-term target is a live camera → AXI4-Stream → processing → display
pipeline, replacing the CPU-written framebuffer with a streaming datapath.

- **Host-capture replay (done, `board/zed-microblaze_axi_webcam_replay`):** a
  frame captured by `scripts/webcam_capture.py` is stored in an on-chip ROM and
  replayed through the streaming Laplacian into the framebuffer. This builds,
  simulates and displays a real frame with no camera attached; see
  [Webcam replay](webcam-replay.md).
- **PS USB host (next, `board/zed-microblaze_axi_webcam_ps`):** the Zynq PS
  receives UVC frames over its USB host port via Linux and moves them to the PL
  with an AXI DMA. `axis_to_pixel_stream` converts AXI4-Stream beats into the
  same `in_*` pixel contract the replay source drives.
- Capture source details (which PS USB port, DMA buffer size, UVC pixel
  format) still need lab time on the board.
- Transport: AXI4-Stream (the decision that motivated the MicroBlaze V
  migration; Wishbone per-transfer overhead was deemed too slow for streaming).
- Processing: **implemented.** `stream_laplacian_top` runs the 3 × 3 kernel over
  a line-buffered sliding window and emits the full filtered frame.
- Display: the filtered frame is written into the framebuffer through the
  Wishbone master and scanned out by the existing VGA master (verified in the
  board-level simulation). A direct AXI4-Stream display path is still future
  work.

### Frame buffering

- Single buffer today, so scan-out and the write-back stream overlap and the
  display tears during a frame. Add a second frame buffer (ping-pong) for
  producer/consumer separation; this also removes the need to document tearing.


### Processor system integration

- Route the PL UART to the Zynq PS UART (the on-board USB-UART bridge is wired to
  PS MIO, not the PL), or add an external USB-serial adapter on the Pmod header.
- Consider moving the frame buffer into Zynq DDR through the PS (AXI4 master) once
  the camera and streaming paths land.

### Architecture evolution

- Replace the hand-written AXI4-Lite-to-Wishbone bridge with a hardened
  AXI4 interconnect once the tool version used supports it outside IP Integrator.
- Add a second frame buffer for producer/consumer separation during streaming.

## Explicitly out of scope (for now)

- Linux on Zynq (PS-side application processor).
- Multi-board / networked image distribution.
- GUI or user-facing control surface.

## Ordering

The roadmap is written in the order the decisions were taken during the migration,
which is also the order in which the deferred items are expected to be picked up:
camera capture (the next step), the remaining streaming source integration, then
PS integration.

See [Design log](design-log.md) for why the AXI4/Stream direction was chosen over
extending the Wishbone fabric.
