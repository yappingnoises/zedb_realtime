# Hardware

**Status:** current for pins, *pending* for the physical VGA connector ·
**Audience:** hardware engineers and lab users

This page is the pin-level reference for the Zedboard build and the checklist
for bringing the design up on a real board.

## Board

| Item | Value |
| --- | --- |
| Board | Digilent Zedboard (Zynq-7020) |
| Part | `xc7z020clg484-1` |
| System clock | 100 MHz oscillator on `Y9` |
| Configuration | JTAG, `build/SOC_top.bit` |
| Constraint file | `RevisionControl/Sources/Constraints/zedboard.xdc` |

Only the PL (fabric) is used. The Zynq processing system, DDR, and the on-board
USB-UART are unused; this milestone is a pure soft-CPU design.

## Pin assignment

### Clock, reset, and status

| Port | Pin | Bank | I/O | Notes |
| --- | --- | --- | --- | --- |
| `clk` | `Y9` | 13 | LVCMOS33 | 100 MHz GCLK |
| `rst` | `P16` | 34 | LVCMOS18 | BTNC, active high |
| `start` | `F22` | 35 | LVCMOS18 | SW0, arms the streaming Laplacian |
| `done` | `T22` | 33 | LVCMOS33 | LD0, high when a frame is done |

`rst` and `start` are in VADJ bank 34/35 and are therefore constrained as
`LVCMOS18`; `done` is in the fixed 3.3 V bank 33.

### VGA output

| Port | Pin | Port | Pin |
| --- | --- | --- | --- |
| `vga_hsync` | `AA19` | `vga_vsync` | `Y19` |
| `vga_red[0]` | `V20` | `vga_green[0]` | `AB22` |
| `vga_red[1]` | `U20` | `vga_green[1]` | `AA22` |
| `vga_red[2]` | `V19` | `vga_green[2]` | `AB21` |
| `vga_red[3]` | `V18` | `vga_green[3]` | `AA21` |
| `vga_blue[0]` | `Y21` | `vga_blue[1]` | `Y20` |
| `vga_blue[2]` | `AB20` | `vga_blue[3]` | `AB19` |

All VGA pins are `LVCMOS33` in bank 33.

> **Pending:** the Zedboard has no VGA connector. The pin list above is a
> reserved 4:4:4 assignment on the PMOD/expansion header; the actual connector
> and DAC wiring must be confirmed in the lab before trusting it. Treat the
> pins as a placeholder, not as a validated interface.

### UART

| Port | Pin | Notes |
| --- | --- | --- |
| `uart_txd` | `Y11` | Pmod JA1, LVCMOS33 |
| `uart_rxd` | `AA11` | Pmod JA2, LVCMOS33 |

The Zedboard USB-UART bridge is wired to the Zynq PS MIO pins, not to the FPGA
fabric. The PL UART therefore cannot reach the USB serial port; it is mapped to
Pmod JA only so the ports remain constrained. The current firmware does not use
it. Reaching the USB-UART would require either routing through the PS or an
external USB-serial adapter on the Pmod header.

## Video timing

The VGA core is pre-programmed for standard VGA:

| Parameter | Value |
| --- | --- |
| Resolution | 640 × 480 |
| Refresh | 60 Hz |
| Pixel clock | 25 MHz |
| Horizontal total / visible | 800 / 640 |
| Vertical total / visible | 525 / 480 |

The 256 × 256 image is displayed 1:1 in the top-left corner of the 640 × 480
frame; the remainder is the blank region produced by the VGA core's default
scan-out address range. Default colour depth is 8 bits per channel internally,
truncated to 4 bits per pin pair for the resistor DAC.

## Bring-up checklist

1. **Power and JTAG.** Connect the Zedboard's JTAG/USB cable, set the boot mode
   jumpers to JTAG, and power on.
2. **Program.** Open Hardware Manager, auto-connect, and program
   `build/SOC_top.bit`.
3. **Reset.** Press BTNC. The CPU should come out of reset within a microsecond
   and enable scan-out shortly after.
4. **Video.** Attach the VGA wiring and confirm a 640 × 480 @ 60 Hz signal with
   the preloaded image in the centre of the screen.
5. **Laplacian.** The firmware arms the datapath at boot, so the streaming
   Laplacian starts on its own. LD0 lights when a filtered frame has been
   emitted and written; on the webcam replay branch the display then shows the
   filtered camera frame.
6. **Repeat.** Press BTNC to reset the pipeline and restart the replay from the
   on-chip frame ROM. The frame buffer keeps its last contents across a reset;
   reprogram the bitstream to restore the preloaded image.

If video is absent, work backwards: check the MMCM lock (visible in hardware
manager), then `vga_hsync`/`vga_vsync` activity with a scope, then the frame
buffer contents over JTAG using the AXI data port.

## Power and configuration notes

- `CFGBVS` is set to `VCCO` and `CONFIG_VOLTAGE` to 3.3 V in the XDC, matching
  the Zedboard's default configuration bank supply.
- The design uses 1 of 4 MMCMs and 81 of 140 block RAM tiles, leaving room for
  the camera input source and the rest of the AXI4-Stream datapath.
- Total on-chip power is reported as 0.271 W in `impl_1` — low enough that no
  thermal work is needed.

## Deferred hardware work

- **VGA connector.** Decide between a PMOD-based resistor DAC and a dedicated
  adapter board, then update the XDC.
- **Camera input.** The roadmap replaces the static image with a live camera
  feed; this needs an input connector and pin constraints.
- **PS integration.** Reaching the on-board USB-UART cleanly is easiest through
  the PS, which is also the natural path for future DDR-resident frames.
