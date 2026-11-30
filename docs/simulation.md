# Simulation

**Status:** current · **Audience:** verification engineers

Four testbenches check the design at very different costs:

| Testbench | Simulator | Time | Checks |
| --- | --- | --- | --- |
| `tb_wb_ram` | Icarus Verilog | < 1 s | RAM protocol and byte enables |
| `tb_stream_laplacian` | Icarus Verilog | < 1 s | Full-frame filtering, delimiters, frame writes |
| `tb_webcam_replay_source` | Icarus Verilog | < 1 s | ROM byte order, delimiters, frame gap, looping |
| `tb_soc` | XSim | 7–8 min | Full SoC boot, bridge, replay stream, scan-out |

Run all four before merging any RTL change.

## Fast RAM check

```bash
./scripts/test_ram.sh
# wb_ram tests passed
```

`tb_wb_ram` drives `wb_ram` through four Wishbone transactions:

1. full-word write and read at address `0x00`,
2. a byte-enable write (`sel=4'b0010`) that must leave the other three bytes
   intact,
3. a full-word write and read at the top of the tested range.

Each check is a `$fatal` on mismatch, so the test either prints the single
`wb_ram tests passed` line or fails loudly.

The script unsets `LD_LIBRARY_PATH` before invoking Icarus. Vivado ships its own
C++ runtime, and leaving it on the path makes `iverilog` load incompatible
libraries.

## Streaming filter check

```bash
./scripts/test_stream.sh
# tb_stream_laplacian: PASSED! 64 pixels, 8 rows, 1 EOF, all written to the frame buffer
```

`tb_stream_laplacian` (`RevisionControl/Sources/Simulation/`) streams an 8 × 8
frame through `stream_laplacian_top` through the `in_valid` / `in_ready`
handshake and checks:

1. **Pixel count.** Exactly `W × H` output pixels, including the last row and
   the last column (edge replication).
2. **Delimiters.** Exactly one `out_eof` pulse and `W` `out_eol` pulses.
3. **Impulse response.** A single non-zero input pixel at (4, 4) yields the
   saturated Laplacian result (255) and zeros everywhere else.
4. **Frame writes.** Every filtered pixel appears in the modelled frame buffer
   at `4 × (row × W + col)`, written under a one-cycle Wishbone ack.

The run prints `tb_stream_laplacian: PASSED!` on success and `$fatal`s on the
first mismatch.

## Webcam replay source check

```bash
./scripts/test_webcam.sh
# tb_webcam_replay_source: PASSED! 7 frames, gap=35 clocks, byte order/delimiters OK
```

`tb_webcam_replay_source` fills the replay ROM with a known pattern
(`pixel k = (k × 7 + 3) & 0xff`, four pixels per word) and runs the source with
an always-ready consumer. It checks byte order inside each packed word, the
`in_eol` / `in_eof` positions, that frames repeat, and that the inter-frame idle
interval is at least `FRAME_GAP`.

Both scripts unset `LD_LIBRARY_PATH` before invoking Icarus (see the note
below).

## Board-level smoke test

```bash
./scripts/build.sh synth   # once, to generate the MicroBlaze V netlist
./scripts/sim_soc.sh
```

Expected tail:

```text
PASS: CPU wrote control word 0x00010001 at t=755000
PASS: hsync_edges=1252 vsync_edges=6 nonzero_pixel_clocks=8424 done_pulses=4
```

`done_pulses=4` means the replay source, the streaming Laplacian and the
frame-write path completed four full filtered frames in the 20 ms simulated —
the display path is fed by real filtered data, not just the preload. The
non-zero pixel count is lower than the static-image milestone because a
Laplacian output is mostly black (only edges are bright).

Note that XSim reports `$time` in picoseconds, so `t=755000` is 755 ns — that
is roughly 250 ns after reset deasserts and after the first instruction fetch
sequence.

### What is checked

`tb_soc` instantiates the real `SOC_top`, with the same `cameraman.mem` and
`firmware.hex` the hardware uses, and:

1. **Boots the CPU.** It waits for `master_arbiter[16]` to become 1. If the
   core never retires an instruction or the bridge never completes the store,
   this fails with the observed control word.
2. **Runs the video timing.** It counts *signal transitions*, not clock cycles,
   on `vga_hsync` and `vga_vsync`, requiring at least 1,000 and 2 respectively
   over 20 ms. Counting edges rather than levels matters because both sync
   signals are active-low pulses; a stuck-at-zero line would otherwise look
   busy.
3. **Delivers pixels.** It requires at least one non-zero 4-bit sample on the
   RGB outputs, proving the VGA master actually fetched frame-buffer data. A
   Laplacian output is mostly black (only edges are bright), so the count is
   thousands, not tens of thousands.
4. **Completes filtered frames.** It counts pulses on `done`
   (`out_eof_stream`) and requires at least one, i.e. the replay source, the
   streaming filter and its frame writes all ran. The current run completes
   four frames in 20 ms.

The 20 ms run covers more than two 60 Hz fields, so the checks cannot pass on a
single lucky pulse.

### Trace output

The testbench also prints:

- `IFETCH` / `IRESP` lines for the first 600 instruction fetches — useful for
  spotting a core that fetches but never retires,
- `DP` lines for the first 16 data-port transactions,
- `BRESP` / `DRESP` lines for every write/read response.

A healthy boot shows dense `IFETCH` traffic followed by one `DP` write to
`0x00040000` and one `BRESP=00`. A core that fetches forever with no `BRESP`
is the signature of the wrong CPU IP — see
[Design log](design-log.md#the-cpu-that-fetched-forever).

## Simulation prerequisites

`tb_soc` compiles the generated MicroBlaze V simulation netlist:

```text
Top.gen/sources_1/ip/microblaze_v_0/microblaze_v_0_sim_netlist.v
```

That file only exists after the project has been created and the IP generated,
which `./scripts/build.sh synth` does. On a clean checkout, synthesis before
simulation is therefore mandatory. The script checks for the file and prints a
clear error rather than letting `xvlog` fail with a missing-module message.

## Source lists

`scripts/sim_soc.sh` contains the explicit compile order. Two details matter:

- Most OpenCores VGA files are Verilog-2001 and are compiled without `-sv`,
  because identifiers such as `do` become reserved words under SystemVerilog.
- `SOC_top.sv`, `axi4_lite_instr_slave.v`, and `tb_soc.sv` are compiled with
  `-sv`.

If you add a source file, add it to the correct list.

## Adding checks

The most valuable additions, roughly in order:

1. **Read-back of the control word.** Have the firmware read `0x0004_0000` after
   writing it and store the result to RAM; the testbench can then verify the
   bridge's read path end to end.
2. **Frame-buffer content check.** After one Laplacian pass, compare a handful of
   known pixels against the expected sharpened values. This converts the
   hardware accelerator from "runs" to "correct".
3. **Video timing conformance.** Measure hsync period and front/back porch
   widths against the 640 × 480 spec instead of only counting edges.
4. **Arbiter stress.** Drive all three masters in parallel and assert that no
   acknowledged transaction is lost or duplicated.

Each of these is a small addition to `tb_soc`; none needs new infrastructure.
