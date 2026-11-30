# Architecture

**Status:** current · **Audience:** hardware and firmware engineers

This page describes how the pieces of the design fit together, what happens on
each bus transfer, and where every address lives. It is the engineering
reference for the Zedboard image-processing SoC built around the MicroBlaze V
RISC-V core and the shared frame buffer.

Pin-level detail is in [Hardware](hardware.md); software behaviour is in
[Firmware](firmware.md); the host-capture webcam route is in
[Webcam replay](webcam-replay.md); how the result is produced and verified is in
[Build and revision control](build.md).

## Design idea

The system is deliberately built around a single memory. There is no DMA engine
and no second copy of the displayed image: the frame buffer *is* the RAM, and
every image consumer is a bus master that reads or writes it directly. On the
USB-webcam replay branch a small read-only source ROM holds the frame that is
being streamed in (see [Webcam replay](webcam-replay.md)); the filtered result
still lands in the shared frame buffer.

This is the methodology of the ITU 2021 thesis (Ch. 7–8): each IP is a master
with direct RAM access, and the CPU enables or disables an IP by writing a bit
in a shared "arbiter activator" word. The VGA master, for example, is bit 16 of
that word.

```mermaid
flowchart LR
    CPU["MicroBlaze V<br/>RV32I (AXI4-Lite)"] -->|"M_AXI_DP"| BR["AXI4-Lite → Wishbone<br/>bridge FSM"]
    CPU -.->|"M_AXI_IP"| IMEM["Instruction memory<br/>axi4_lite_instr_slave"]
    CAM["Webcam replay source<br/>256 × 256 frame ROM"] -->|"in_valid / in_ready<br/>pixel stream"| LAP
    BR -->|"Wishbone master 0"| ARB
    LAP["Laplacian filter<br/>3 × 3 (stream in →<br/>frame write out)"] -->|"Wishbone master 1"| ARB
    VGA["VGA scan-out<br/>640 × 480 @ 60 Hz"] -->|"Wishbone master 2"| ARB
    ARB["3-way round-robin<br/>Wishbone arbiter"] --> RAM[("Shared RAM<br/>256 KiB × 32 bit<br/>frame buffer")]
```

## Clocking

| Domain | Source | Frequency | Used by |
| --- | --- | --- | --- |
| System | board GCLK, pin `Y9` | 100 MHz | CPU, bridge, arbiter, RAM, streaming Laplacian |
| Pixel | `MMCME2_BASE` ×10 ÷40 → `BUFG` | 25 MHz | VGA timing generator and pixel pipeline |

The MMCM is instantiated directly in `SOC_top` (not through the Clocking
Wizard) so the design stays readable in plain RTL. The pixel domain only meets
the system domain inside the VGA core's asynchronous FIFO, so the two clocks
are declared asynchronous in the constraints.

## Buses

Two bus protocols coexist on purpose:

- **AXI4-Lite** on the CPU side. MicroBlaze V only speaks AXI, and the AXI4
  interconnect IP was not usable outside the IP Integrator in the tool version
  this project targets. A small hand-written AXI4-Lite slave (the bridge FSM in
  `SOC_top`) therefore converts AXI4-Lite transfers into Wishbone transactions.
- **Wishbone** on the accelerator side. The Laplacian filter and the OpenCores
  VGA core were already Wishbone masters, and Wishbone maps onto a simple
  shared-RAM arbiter with almost no logic.

Only one outstanding transaction is allowed between the bridge and the RAM
slave, which is why the arbiter can stay simple.

### Instruction fetch

MicroBlaze V has separate instruction and data ports. Instructions come from a
dedicated 64 KiB block-RAM slave (`axi4_lite_instr_slave`), loaded at power-up
from `firmware.hex` with `$readmemh`. It implements read-only AXI4-Lite: write
channels are tied off with dummy ready signals, and reads use `araddr[15:2]` as
the word index. Keeping code out of the shared RAM means the whole 256 KiB data
RAM is available for pixels.

## Memory map

| Address | Size | Contents |
| --- | --- | --- |
| `0x0000_0000` – `0x0003_FFFF` | 256 KiB | Frame buffer, one 32-bit word per pixel |
| `0x0004_0000` | 4 B | `master_arbiter` control word (decoded in the bridge) |
| Instruction memory | 64 KiB | Separate AXI slave, CPU fetch only (not in the data map) |
| Replay source ROM | 64 KiB | Separate read-only BRAM inside `webcam_replay_source`, not in the address map |

Pixel `(row, column)` is at `FB_BASE + ((row × 256) + column) × 4`, i.e. word
`row × 256 + column`. The low byte of the word carries the grayscale value; the
upper 24 bits are unused by the Laplacian filter and the VGA path. The
frame-buffer init file (`cameraman.mem`) and the replay source ROM
(`webcam_source.mem`) use different packing; see
[Webcam replay](webcam-replay.md#frame-formats).

### The control word

`master_arbiter` is a 32-bit register inside the bridge FSM. It is *not* in RAM
because the frame buffer fills the entire 64 KiB RAM, and a control word at any
in-RAM address would alias a visible pixel.

| Bit | Name | Meaning |
| --- | --- | --- |
| 0 | `lstart` | One-shot start pulse for the streaming Laplacian master (`lstart_q`) |
| 16 | `vga_en` | 1 = VGA master reads the frame buffer and drives video |

The remaining bits are reserved for future masters (camera capture, additional
streaming stages). Firmware writes with byte enables, so a byte write to
`0x0004_0002` sets bit 16 without disturbing other bits.

Reads of the control word return `master_arbiter` directly from the bridge and
never touch Wishbone.

## Master activation path: CPU write → VGA enable and stream start

**Source:** `SOC_top.sv` (bridge FSM + activator logic)

### Purpose

The CPU activates a hardware master by writing to the control word at
`VGA_CTRL_ADDR` (`0x0004_0000`).

### Combinational detection

A write to the control-word address is recognised combinationally from the
Wishbone signals presented to the RAM slave:

```verilog
wire act_wr = wbs_ram_cyc & wbs_ram_stb & ~wbs_ram_ack & wbs_ram_we &
           (wbs_ram_adr[31:2] == VGA_CTRL_ADDR[31:2]);
```

After the byte-lane latch in the write state, the decoded value drives the
VGA master enable, and bit 0 is latched as a one-shot start pulse for the
streaming Laplacian:

```verilog
if (wb_cpu_sel[k]) master_arbiter[8*k +: 8] <= wdata_q[8*k +: 8];
if (wb_cpu_sel[0] && wdata_q[0]) lstart_q <= 1'b1;   // arm the stream once
wire vga_en = master_arbiter[16];
```

`lstart_q` is cleared in `S_WRITE_WAIT`, so one control write produces a single
start pulse regardless of how long the register value stays set.

### Cycle behaviour

| Cycle | Transfer | Action |
| --- | --- | --- |
| N | write to `0x0004_0000` | Wishbone write; activator captured at posedge |
| N+1 | Wishbone acknowledge | Arbiter sees ACK; no re-trigger |

## VGA register-programming FSM

**Source:** `wb_vga_top.v` (OpenCores Enhanced VGA/LCD core wrapped as a Wishbone
master) + the wishbone arbiter in front of it.

The VGA master runs a small internal state machine that programs the core's
video timing registers over Wishbone before starting scan-out:

| State | Meaning | Wishbone write performed |
| --- | --- | --- |
| `S_HTIM` | Horizontal timing | addr `0x008`, data `HTIM` |
| `S_VTIM` | Vertical timing | addr `0x00C`, data `VTIM` |
| `S_HVLEN` | H/V (sync + blank) length | addr `0x010`, data `HVLEN` |
| `S_VBAR` | Vertical blanking base addr | addr `0x014`, data `FB_BASE` |
| `S_CTRL` | Control register | addr `0x000`, data `CTRL_CFG` with `VEN` from `enable_i` |
| `S_RUN` | Run / wait for enable | no write; watches `enable_i` |

After reset the FSM waits in `S_RUN` with `enable_i` low; the CPU write of the
control word makes `enable_i` (`master_arbiter[16]`) high, the FSM returns to
`S_CTRL`, rewrites the control register with `VEN=1`, and returns to `S_RUN`.

## Framebuffer read / pixel delivery pipeline

1. While disabled, the VGA master sits in `S_RUN` and never issues a Wishbone
   read.
2. On CPU activation, `enable_i` changes and the FSM reprograms the control
   register, then enters the read bursts.
3. Wishbone read: `wbm_cyc_o=1`, `wbm_stb_o=1`, `wbm_we_o=0`; the shared RAM
   performs the read and pulses the acknowledge.
4. The core latches pixel data (EOL/EOL/EOF flags as implemented by the core)
   and delivers pixels through its asynchronous FIFO into the pixel domain.

## Pixel packing, grayscale conversion, DAC mapping

- Framebuffer word (32-bit): pixel occupies the **low byte** `[7:0]`.
- Grayscale (`GRAY=1`): the single byte is replicated onto R, G and B channels.
- The core output is an 8-bit channel value; the board DAC is 4-bit per colour, so
  the mapping takes the upper nibble `[7:4]`.
- Output registers are clocked in the pixel clock domain; blanked periods force
  the colour to zero.

## Arbitration

`wb_arbiter_3` is a three-master, one-slave round-robin arbiter. All masters
present full 32-bit addresses and 4-bit byte selects; the arbiter forwards the
winner to `wb_ram` and returns the acknowledge.

Round-robin is the right choice here:

- The VGA master must sustain roughly one read per pixel clock (25 MHz) during
  active video.
- The Laplacian filter bursts reads and writes while a frame is processed.
- The CPU is comparatively slow and tolerant of latency.

A fixed priority scheme would let the Laplacian starve video; round-robin gives
each master a bounded wait. Because the pixel FIFO in the VGA core absorbs
short stalls, the scan-out stays visually glitch-free.

## Laplacian engine

`stream_laplacian_top` is the Wishbone master behind the real-time frame path.
It consumes a pixel stream (`in_valid` / `in_ready` / `in_eol` / `in_eof`) and
emits the filtered frame as a stream (`out_valid` / `out_eol` / `out_eof`),
writing each output pixel into the frame buffer through its Wishbone master
port. A `W × H` input frame always produces exactly `W × H` output pixels: the
top row of the first output row and the bottom row of the last output row are
replicated so every input pixel is accounted for.

- **Kernel:** the classic 3 × 3 Laplacian, centre weight +4 and four orthogonal
  neighbours −1. Multiply-by-four is a shift, negation is a sign flip, so the
  datapath is adders only — no DSP inference.
- **Edge handling:** the left/right neighbours clamp to the row border, matching
  the original in-place engine's clamped addressing. No separate border pass is
  needed. `in_eol` is captured with the last pixel of each row so the last
  column is filtered too.
- **Line buffers:** three line buffers hold rows `R-2`, `R-1`, `R`, giving the
  full 3 × 3 window; ping-pong snapshot banks (`er*c` / `er*n`) let the buffers
  keep filling while a filtered row is emitted.
- **Control:** `start_i` is a one-shot pulse from the bridge decoded from
  control-word bit 0 (`lstart_q`); it clears the pipeline so a fresh stream
  starts cleanly. `done` is the `out_eof_stream` pulse, asserted on the last
  filtered pixel of a frame — after that pixel has been accepted for write-back.
- **Frame write:** output pixel `(row, col)` is stored at
  `RAM_BASE + 4 × (row × IMG_WIDTH + col)` (low byte of the 32-bit word) through
  arbiter master 1. Exactly one write is outstanding at a time: the emitter
  waits for `wbm_ack_i` before presenting the next pixel, so no pixel is
  dropped, at the cost of a write-limited pixel rate (2–3 system clocks).
- **Accumulator width:** 12 bits signed; output saturates to `[0, 255]`.

The in-place engine (`wb_laplacian_top` with `laplacian_fsm`, `laplacian_mac`,
`laplacian_addr_gen`) is no longer compiled into the design; the streaming
module replaces it as arbiter master 1. `scripts/sim_soc.sh` compiles the
streaming module for the board-level test.

## Replay source

`webcam_replay_source` stands in for the camera capture block on the
host-capture branch. It holds a 256 × 256 frame in a 16 384-word BRAM (four
pixels per word) and drives the filter's `in_*` port with the identical
handshake a real capture block will use.

- **Pacing:** `PIXEL_DIV` (default 4) sets the minimum clocks per pixel, and
  `in_ready` back-pressure slows it further, matching the frame-write-limited
  filter.
- **Delimiters:** `in_eol` on the last column, `in_eof` on the last pixel of the
  frame.
- **Looping:** frames repeat forever after `enable_i` (control-word bit 0),
  with `FRAME_GAP` (default 512) idle clocks between them so the filter can
  finish emitting and writing the final row.
- **Packaging:** `scripts/webcam_capture.py` captures the frame on the host and
  writes the ROM image; see [Webcam replay](webcam-replay.md).

The VGA scan-out master (arbiter master 2) is unchanged: it reads the frame
buffer the stream writes and displays the filtered frame.


## VGA engine

The display path wraps the OpenCores *Enhanced VGA/LCD core* so it looks like
one more Wishbone master (`wb_vga_top.v`):

1. While `enable_i` (bit 16) is low, the core is held in reset and never drives
   the bus.
2. When enabled, the core's built-in register FSM is pre-programmed with the
   640 × 480 @ 60 Hz timing set.
3. Its character-memory read port is replaced by a Wishbone read of the frame
   buffer. Each fetched word is latched into the core's pixel FIFO.
4. The low byte is replicated onto R, G and B and truncated to 4 bits per
   channel for the board's resistor DAC.

## Reset

Reset is a single active-high signal (`rst`). It resets the CPU, the bridge, the
arbiter, both accelerator FSMs, and the VGA core. The MMCM is reset with the same
signal, and the design relies on `LOCKED` before video timing becomes
meaningful; the firmware delay loop provides ample margin in practice.

## Resource use (routed, `impl_1`)

| Resource | Used | Available | Utilisation |
| --- | --- | --- | --- |
| Slice LUTs | 2,239 | 53,200 | 4.2 % |
| Slice registers | 1,570 | 106,400 | 1.5 % |
| Block RAM tiles | 81 | 140 | 57.9 % |
| MMCM | 1 | 4 | 25 % |

Block RAM dominates because the frame buffer is real dual-port memory plus the
instruction memory and the VGA FIFOs. See [Build and revision control](build.md#reports)
for how these numbers are produced.

---

*End of architecture documentation.*
