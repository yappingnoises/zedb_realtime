# Design log

**Status:** current · **Audience:** hardware and firmware engineers

This page records the engineering decisions behind the Zedboard image-processing
SoC: what was considered, what was chosen, why, and what happened afterwards.
It is the successor of the former top-level design decision log and is kept as
the single referrable place for design rationale.

Related pages: [Architecture](architecture.md) for the resulting structure,
[Build and revision control](build.md) for how the result is produced,
[Roadmap](roadmap.md) for deferred work.

## Why MicroBlaze V and AXI4

**Status:** accepted · **Date:** 2026-11 (migration branch `board/zed-microblaze-axi`)

### Context

The design under migration (originally the Nexys4 DDR framebuffer + VGA demo,
then ported) ran an open-source RISC-V core over a hand-built
Wishbone/xBUS fabric. The Laplacian filter and the VGA scan-out master were
Wishbone masters arbitrated over a single shared frame-buffer RAM.

### Considered options

1. **Keep the NEORV32 core; retarget only.** Port the Artix-7 part to the
   Zynq-7000 device on the Zedboard and keep the Wishbone fabric. Smallest
   immediate delta, but defers the protocol migration and leaves the slower
   Wishbone handshaking in the critical path.
2. **Replace with MicroBlaze V from the Vivado IP catalog and move to AXI4.**
   MicroBlaze V natively speaks AXI4 (master → AXI4 interconnect → memory IP,
   see Xilinx UG1911), and ships hardened infrastructure (caches, interrupts,
   debug).

### Decision

Adopt option 2 for the new substrate: MicroBlaze V + AXI4, with the target
being AXI4-Stream for real-time frame flow.

### Rationale

- Wishbone per-transfer overhead was already identified as a bottleneck; AXI4 /
  AXI4-Stream aligns the architecture with where it is heading.
- MicroBlaze V offloads protocol and infrastructure work to a hardened IP,
  reducing custom fabric effort and improving maintainability.
- The reusable hardware (Laplacian filter, VGA scan-out, frame-buffer contract)
  can be re-expressed over AXI4 later without touching the CPU.

### Consequences

- NEORV32 sources and the xBUS/Wishbone substrate became obsolete on this
  branch; removal was sequenced with the port.
- FPGA-side masters (Laplacian, VGA) were reworked to Wishbone for one milestone
  and then bridged to AXI4 through a hand-written AXI4-Lite-to-Wishbone bridge,
  so the existing masters stayed reusable.

## CPU selection

**Status:** accepted · **Date:** 2026-11-25

See also [Firmware](firmware.md) for the software side of this decision.

### Context

The IP initially instantiated as "MicroBlaze V" turned out to be
`xilinx.com:ip:microblaze:11.0` — the **classic** MicroBlaze soft-core, not the
RISC-V MicroBlaze V. The two are easily confused.

### The CPU that fetched forever

**Status:** resolved · **Date:** 2026-11-25

**Symptom.** The classic MicroBlaze master issued a clean, monotonically
increasing instruction-fetch stream (correct `M_AXI_IP_RDATA` values matching the
`$readmemh` firmware image) but never redirected the program counter and never
retired a single instruction. Toggling endianness, disabling the debug core,
disabling the LMB, and forcing instruction stalls had no effect, because the
control logic of a different ISA core was simply not executing the RV32I words.

**Isolation.** The board-level smoke test traced instruction fetches
(`IFETCH` / `IRESP`) alongside data-port transactions (`DP`, `BRESP` / `DRESP`)
and showed a fetch stream with no corresponding PC movement and no data-port
activity.

**Fix.** Recreate the IP as the RISC-V core:

```tcl
create_ip -name microblaze_riscv -vendor xilinx.com -library ip \
    -version 1.0 -module_name microblaze_v_0
```

The reliable check afterwards is the IP definition value:
`xilinx.com:ip:microblaze_riscv:1.0`.

### MicroBlaze V configuration

| Parameter | Value | Meaning |
| --- | --- | --- |
| `C_D_AXI` | 1 | AXI4 master for data accesses |
| `C_I_AXI` | 1 | AXI4 master for instruction fetch |
| `C_D_LMB` / `C_I_LMB` | 0 / 0 | Local Memory Bus not used (AXI4-only path) |
| `C_M_AXI_DP_DATA_WIDTH` / `C_M_AXI_DP_ADDR_WIDTH` | 32 / 32 | 32-bit data, 32-bit address |
| `C_M_AXI_DP_EXCLUSIVE_ACCESS` | 0 | no exclusive accesses |
| `C_USE_DCACHE` / `C_USE_ICACHE` / `C_USE_MMU` | 0 / 0 / 0 | no caches, no MMU |
| `C_INTERCONNECT` | 2 | AXI4 infrastructure |
| `C_ENDIANNESS` | 0 | little-endian, matches RV32I `$readmemh` word order |

**Note:** `C_INTERCONNECT=2` selects the AXI4-interconnected configuration.
A configuration change only takes effect after `generate_target all` **and** a
re-run of the IP synthesis step (`microblaze_v_0_synth_1`); otherwise synthesis
silently reads the stale DCP.

## Why a hand-written AXI4-Lite bridge

**Status:** accepted · **Date:** 2026-11

The AXI4 interconnect IP used by MicroBlaze V was only supported inside the IP
Integrator in the installed tool version, so a plain Block Design was not an
option. The decision was therefore to keep the existing Wishbone masters and add
a small AXI4-Lite slave implemented as a five-state FSM
(`S_IDLE`, `S_READ`, `S_READ_WAIT`, `S_WRITE`, `S_WRITE_WAIT`) in `SOC_top`. The
bridge converts one AXI4-Lite transfer into one Wishbone master-0 transaction and
returns the Wishbone acknowledge as the AXI response.

## Framebuffer layout

**Status:** accepted · **Date:** 2026-11

The frame buffer is 256 × 256 pixels at 32 bits per word = 65,536 words = the
entire 256 KiB of shared RAM, so it starts at word 0.

Because the frame buffer fills the whole RAM, the "arbiter activator" control
word cannot live at an in-RAM address without aliasing a visible pixel. It is
therefore placed just above the RAM:

- Frame buffer: `0x0000_0000` – `0x0003_FFFF`
- Control word (`master_arbiter`, decoded locally by the bridge): `0x0004_0000`

The CPU enables a hardware master by writing to the control word; the VGA master
listens on **bit 16** (`vga_en`). Byte-lane writes via the Wishbone `WSTRB`
mechanism let a firmware write bit 16 without disturbing the other bits.

## Real-time streaming Laplacian

**Status:** accepted · **Date:** 2026-11-26 · **Branch:** `board/zed-microblaze_axi_cam`

The in-place Laplacian pass (`wb_laplacian_top` + `laplacian_fsm`) processes a
frame held in RAM, so the frame rate is bounded by Wishbone arbitration and the
read-modify-write cadence, and it only ever re-filters content the CPU put
there. The real-time path needs the opposite shape: consume pixels as they
arrive and produce filtered pixels at the same rate.

`stream_laplacian_top` therefore replaces the in-place engine with a streaming
pipeline:

- **Ingest:** `in_valid` / `in_ready` / `in_eol` / `in_eof` plus `in_pixel`.
  Three line buffers hold rows `R-2`, `R-1`, `R`, so a 3 × 3 window is always
  available. The source may stall at any time; back-pressure is handled by the
  handshake.
- **Emission:** a sliding-window scan emits the filtered frame
  (`out_valid` / `out_eol` / `out_eof`), with ping-pong snapshot banks so the
  line buffers can keep filling while a row is being emitted. The last row and
  the last column are included (edge replication), so `W × H` input pixels
  produce exactly `W × H` output pixels — the first version dropped them.
- **Write-back:** each emitted pixel is written into the framebuffer at
  `RAM_BASE + 4 × (row × IMG_WIDTH + col)` through the Wishbone master port
  (arbiter master 1). Exactly one write is outstanding at a time
  (`wbm_ack_i` gates the next pixel), so no filtered pixel is lost.
- **Completion:** `done` is the `out_eof_stream` pulse, i.e. the frame is
  filtered *and* written back when it asserts.

The existing VGA scan-out master (arbiter master 2) is unchanged: it reads the
framebuffer the stream writes and displays the filtered frame.

### Bugs found while making the stream real

The first streaming implementation simulated cleanly only because it was never
given a real frame. Writing a full-frame test exposed:

- the frame-write address omitted the `× 4` byte scaling,
- the last pixel of every row (the `in_eol` pixel) was never written,
- the last output row was never emitted,
- `emit_col` was 8 bits, so `emit_col == IMG_WIDTH` could never be true at
  width 256 and emission ran off the end,
- the `in_eol` pixel was written into the line buffer after the window snapshot
  and the shift, so it landed in the wrong row.

All five are fixed and covered by `tb_stream_laplacian`, which now checks the
full `W × H` output and every frame-buffer word. The lesson is recorded here
because the earlier `W × (H − 1)` "expected" count was itself a symptom.

A sixth bug was found while closing the synthesis timing gap (see below): the
pipeline stage introduced for timing closure initially allowed the capture and
issue stages to fire in the same cycle, which orphaned the freshly captured
pixel; capture is now gated with `!em_f_vld`.

## Timing closure of the streaming emitter

**Status:** accepted · **Date:** 2026-11-30

The single-clock emitter (`em_col` register -> RAM window taps -> Laplacian sum
-> output register / Wishbone write) missed timing closure on the Zedboard part
(100 MHz pixel clock), with a worst negative slack of about -2.9 ns on the routed
design.

A pipeline stage was inserted between the line-buffer window taps and the
filtered output register / Wishbone write-back: the taps and the pending-write
metadata (`em_w0_q..em_w4_q`, `em_f_vld`, `em_f_eol`, `em_f_eof`, `em_f_adr`) are
registered first, and the Laplacian sum, the `out_*` stream and the Wishbone
write are issued from that stage. The full-frame Icarus testbench re-run after
the change passes, and the design was rebuilt to confirm timing closure.

## Webcam replay source

**Status:** accepted · **Date:** 2026-11-26 · **Branch:** `board/zed-microblaze_axi_webcam_replay`

The camera cannot be attached in simulation, and the lab slot for the physical
Zedboard is later. To integrate and validate the *whole* pipeline anyway, the
branch adds `webcam_replay_source`: a host-captured 256 × 256 grayscale frame
is stored in a 16 384-word ROM (four pixels per word, little-endian byte lanes)
and replayed into the filter's `in_*` port.

### Considered options

1. **Wait for the camera and build only the PS path.** Nothing can be
   demonstrated until the USB host stack, DMA and connector are working.
2. **Preload the framebuffer and keep the static image demo.** No filtering
   happens; the streaming path stays unproven.
3. **Replay a stored frame through the real stream interface.** Builds and
   simulates the entire camera → Laplacian → framebuffer → VGA path on real
   data now, and keeps the stream contract identical so the PS capture block
   can replace the source later without touching the filter.

### Decision

Option 3. The replay source is deliberately a *source*, not a fake framebuffer:
it obeys the same `in_valid` / `in_ready` / `in_eol` / `in_eof` contract the
PS-side `axis_to_pixel_stream` adapter will drive, so swapping it is a
one-instance change in `SOC_top`.

The ROM packs four pixels per 32-bit word to stay at 64 KiB; the framebuffer
keeps one pixel per word because the VGA core reads one word per displayed
pixel in 32 bpp mode. `scripts/webcam_capture.py` writes both images from the
same captured frame, so the display shows the still frame from reset and the
filtered frame once the stream starts overwriting it.

The source paces itself (`PIXEL_DIV`, default 4 clocks per pixel) because the
frame-write path is the throughput limit, and idles `FRAME_GAP` clocks between
frames so the filter can emit and write the last row. Back-pressure via
`in_ready` remains the correctness guarantee.

### Consequences

- Single-frame buffering: the VGA master scans the buffer while the stream
  rewrites it, so tearing is expected. A second frame buffer is tracked in the
  roadmap.
- The PS branch can reuse the entire filter/display side unchanged; only the
  source block and its DMA plumbing are new.


## Verification history

**Status:** current · **Date:** 2026-11-26

- Full simulation (`RevisionControl/Sources/Simulation/tb_soc.sv` via
  `scripts/sim_soc.sh`) passes with the replay source and the rewritten
  streaming filter in place:
  - `PASS: CPU wrote control word 0x00010001 at t=755000`
  - `PASS: hsync_edges=1252 vsync_edges=6 nonzero_pixel_clocks=8424 done_pulses=4`
- Unit simulation (`tb_stream_laplacian` via `scripts/test_stream.sh`, Icarus
  Verilog) passes: `W × H` output pixels (64 for an 8 × 8 frame), 8 row
  delimiters, a single EOF, the expected impulse response, and every pixel
  written to the modelled frame buffer at `4 × (row × W + col)`.
- Unit simulation (`tb_webcam_replay_source` via `scripts/test_webcam.sh`,
  Icarus Verilog) passes: byte order inside the packed ROM words, row/frame
  delimiters, frame repetition and the inter-frame gap.
- Synthesis and implementation on the Zedboard part (`xc7z020clg484-1`, Vivado
  2025.2) complete with 0 errors and 0 critical warnings; bitstream written
  successfully with the replay source and the rewritten stream.

See [Build and revision control](build.md) and [Release notes](release-notes.md)
for the measured values and their sources.

## Open questions

- Zynq PS USB host path: how the PS receives UVC frames from the webcam, which
  AXI DMA configuration moves them into the PL, and how the buffer is handed to
  the `in_*` stream. Tracked on the `webcam_ps` branch.
- Physical VGA connector / DAC wiring on the Zedboard: pending lab inspection.
- Board-level bring-up of the generated bitstream, including the real VGA
  display and camera connector (simulation is currently the only validated
  path).
- A second frame buffer to remove the tearing caused by single-buffer
  producer/consumer overlap.

See [Roadmap](roadmap.md).
