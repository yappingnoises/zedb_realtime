# Webcam replay

**Status:** current · **Audience:** hardware and software engineers, lab users

This branch brings a **real webcam frame** into the image pipeline without any
camera hardware attached to the board. A frame is captured on the PC, converted
to 256 × 256 grayscale, stored in a small on-chip ROM, and replayed into the
streaming Laplacian filter. The filter writes the result into the shared frame
buffer, and the VGA master scans it out exactly as before.

It is the first of two webcam routes:

| Branch | Source of pixels | State |
| --- | --- | --- |
| `board/zed-microblaze_axi_webcam_replay` (this one) | Host-captured frame in on-chip ROM | Simulated, builds a bitstream |
| `board/zed-microblaze_axi_webcam_ps` | Zynq PS USB host → AXI DMA → AXI4-Stream | Scaffold, needs the lab |

The replay branch exists so the whole *camera → filter → frame buffer → VGA*
path can be integrated, simulated and programmed **before** the USB host stack,
DMA engine and camera connector are available in the lab.

## Datapath

```mermaid
flowchart LR
    HOST["PC<br/>scripts/webcam_capture.py"] -->|"webcam_source.mem"| ROM
    ROM["webcam_replay_source<br/>16384 × 32-bit BRAM<br/>(4 pixels per word)"] -->|"in_valid / in_ready<br/>in_eol / in_eof<br/>8-bit pixel"| LAP
    LAP["stream_laplacian_top<br/>3 × 3 line-buffered filter"] -->|"Wishbone master 1<br/>one frame write per pixel"| ARB
    ARB["3-way Wishbone arbiter"] --> RAM[("Frame buffer<br/>64K × 32-bit")]
    VGA["VGA scan-out<br/>master 2"] -->|"read"| ARB
    RAM -->|"read"| VGA
```

The replay source implements the same `in_*` contract a real capture block will
use, so swapping it for `axis_to_pixel_stream` (PS branch) is a one-instance
change in `SOC_top.sv`.

## Control and timing

The CPU arms everything with one control-word write at `0x0004_0000`:

| Bit | Meaning |
| --- | --- |
| 0 | Laplacian start (one-shot `lstart_q`) — arms the replay source and the filter |
| 16 | VGA master enable (`master_arbiter[16]`) |

Firmware writes `0x0001_0001` at boot. `lstart_q` is a single-cycle pulse, so
the replay source latches it as a level (`run`) and the filter starts from it.

Once armed the source runs forever:

1. fetch the packed ROM word for the next pixel (registered BRAM read),
2. present the pixel with `in_valid`, wait for `in_ready`,
3. assert `in_eol` on the last column of each row and `in_eof` on the last
   pixel of the frame,
4. after `in_eof`, idle for `FRAME_GAP` clocks (default 512) so the filter can
   emit and write out the final row, then restart at pixel 0.

`PIXEL_DIV` (default 4) sets the minimum spacing between pixels. In a 100 MHz
system one filtered pixel takes roughly 2–3 clocks of Wishbone frame-write time
plus arbitration, so the source is deliberately paced rather than free-running.
`in_ready` back-pressure slows it down further if the write path stalls, so no
pixel is ever dropped.

## Frame formats

There are two packing formats, and they are **not interchangeable**:

| File | Consumer | Format |
| --- | --- | --- |
| `webcam_source.mem` | `webcam_replay_source` ROM | 4 pixels per 32-bit word, little-endian byte lanes: pixel `4k` in bits `[7:0]`, `4k+1` in `[15:8]`, … |
| `cameraman.mem` | frame-buffer preload | 1 pixel per 32-bit word, value replicated in all four byte lanes (`0xpppppppp`) |

The replay ROM packs four pixels per word to stay at 16 384 words (64 KiB).
The frame buffer uses one pixel per word because the VGA core runs in 32 bpp
mode and reads exactly one 32-bit word per displayed pixel; the framebuffer
init replicates the byte so byte-enable writes stay coherent.

The same frame appears in both files, so the display shows the captured image
immediately after reset and then the filtered frame replaces it as the stream
writes.

## Capturing a frame

```bash
# live USB webcam (default /dev/video0)
./scripts/webcam_capture.py

# a still image or the first frame of a video file
./scripts/webcam_capture.py --input photo.jpg

# deterministic pattern, no camera or input file needed
./scripts/webcam_capture.py --test-pattern

# preview the 256 × 256 grayscale frame that will be used
./scripts/webcam_capture.py --input photo.jpg --preview /tmp/frame.png
```

The script centre-crops to a square, resizes to 256 × 256 with Lanczos, and
writes both memory images into `RevisionControl/Sources/Data/`. A live device
is captured through `ffmpeg` (V4L2), keeping the last of `--frames` frames
(default 5) so the exposure has settled.

## Building

```bash
./scripts/build.sh webcam                 # capture from /dev/video0, then synth + impl
./scripts/build.sh webcam photo.jpg       # capture from a still image
./scripts/build.sh webcam /dev/video2     # capture from a specific V4L2 device
```

Then program `build/SOC_top.bit` as usual. Note: `./scripts/build.sh image`
still preloads only the frame buffer (static display, no filtering), while
`webcam` writes both memory images and keeps the replay source running.

## Simulation

Two Icarus Verilog unit tests cover the new blocks:

```bash
./scripts/test_stream.sh     # stream_laplacian_top: full W×H output, delimiters, frame writes
./scripts/test_webcam.sh     # webcam_replay_source: byte order, eol/eof, frame gap
```

`tb_stream_laplacian` streams an 8 × 8 frame with an impulse at (4,4) and checks
that all 64 pixels come out (including the last row and column), that there are
8 `eol` pulses and exactly one `eof`, that the impulse saturates to 255, and
that every pixel is written to the frame buffer at `4 × (row × 8 + col)`.

`tb_webcam_replay_source` fills the ROM with a known packed pattern and checks
byte order, row delimiters, one `eof` per frame, frame repetition and the
`FRAME_GAP` interval.

The board-level XSim test (`./scripts/sim_soc.sh`) now also requires a filtered
frame: `tb_soc` fails unless `done` (`out_eof_stream`) pulses at least once,
i.e. the replay source, filter and frame-write path all ran.

## What to expect on screen

- At reset the framebuffer preload is displayed: the captured frame, static.
- Once firmware arms the datapath the filtered frame is written over it. The
  display shows the Laplacian (edges bright, flat areas black).
- Because there is a single frame buffer, the VGA master may scan the buffer
  while the stream is rewriting it, so **tearing is expected** during the
  transition and across frames. A second frame buffer (producer/consumer
  ping-pong) is listed in the roadmap.

## Files

| File | Purpose |
| --- | --- |
| `RevisionControl/Sources/RTL/webcam_replay_source.v` | Byte-packed ROM replay source |
| `RevisionControl/Sources/RTL/stream_laplacian_top.v` | Handshake input, full-frame emission, frame writes |
| `RevisionControl/Sources/Simulation/tb_webcam_replay_source.v` | Source unit test |
| `RevisionControl/Sources/Simulation/tb_stream_laplacian.v` | Filter unit test |
| `scripts/webcam_capture.py` | Host capture → memory images |
| `scripts/frame_formats.py` | Shared packing helpers |
| `scripts/test_webcam.sh`, `scripts/test_stream.sh` | Icarus entry points |
| `RevisionControl/Sources/Data/webcam_source.mem` | Packed replay ROM image |
| `RevisionControl/Sources/Data/cameraman.mem` | Frame-buffer preload |

The PS-based route (Zynq USB host → AXI DMA → AXI4-Stream) is the next branch;
see [Roadmap](roadmap.md).
