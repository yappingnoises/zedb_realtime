# Firmware

**Status:** current · **Audience:** software engineers

The CPU-side program is intentionally tiny. The frame buffer is pre-loaded and
the streaming Laplacian master filters frames in hardware, so the firmware's
only job in this milestone is to arm the stream (control-word bit 0) and enable
scan-out (bit 16).

## The program

`firmware/firmware.S` is three instructions:

```asm
_start:
    li   t0, 0x00040000      # master_arbiter control word
    li   t1, 0x00010001      # bit 0 = streaming Laplacian start, bit 16 = VGA enable
    sw   t1, 0(t0)           # arm the stream + switch the VGA master on
1:  j    1b                  # park the core
```

Two instructions build the address (`lui` + `addi`), one stores, and one spins.

## Memory map from software's point of view

| Address | Access | Meaning |
| --- | --- | --- |
| `0x0000_0000` … `0x0003_FFFF` | read/write | Frame buffer, 65,536 words, one byte of grayscale per word |
| `0x0004_0000` | read/write | `master_arbiter` control word |

Pixel addressing:

```c
#define FB_BASE    0x00000000u
#define VGA_CTRL   0x00040000u

static inline volatile uint32_t *pixel(int row, int col) {
    return (volatile uint32_t *)(FB_BASE + ((row * 256 + col) << 2));
}
```

## Enabling video

At boot the firmware issues a single control write:

```c
*(volatile uint32_t *)VGA_CTRL = (1u << 16);   /* VGA on  */
*(volatile uint32_t *)VGA_CTRL = 0u;           /* VGA off */
```

(bit 0 = one-shot streaming-Laplacian start, bit 16 = VGA scan-out enable; the
boot value `0x00010001` sets both in one write). The bridge decodes this
address locally, honours `WSTRB`, and never issues a Wishbone cycle for it.
Reading the address returns the current control word, which is useful for
verifying the write over JTAG.

## Building

```bash
./scripts/build_firmware.sh
```

The script needs a `riscv64-unknown-elf` toolchain (override with
`RISCV_TOOLCHAIN=/path/to/bin`). It produces:

- `firmware/firmware.elf` and `firmware/firmware.bin` — build artefacts,
  git-ignored.
- `RevisionControl/Sources/Data/firmware.hex` — the `$readmemh` image read by
  `axi4_lite_instr_slave.v`, **checked in**.

The conversion is done by `scripts/bin2hex32.py`, which packs the binary into
little-endian 32-bit words and pads the image to the 16,384-word instruction
memory depth. The padding matters: an uninitialised instruction word decodes as
an illegal instruction, and the core would trap instead of parking in the spin
loop.

### Toolchain notes

- `-march=rv32i -mabi=ilp32 -nostdlib -nostartfiles`
- Linked at address `0x0` with `_start` as the entry point.
- `--no-relax` avoids linker relaxation changing the hand-written instruction
  sequence.
- Little-endian is required: the MicroBlaze V is configured with
  `C_ENDIANNESS=0`, matching the word order produced by `bin2hex32.py`.

## Extending the firmware

The obvious next steps, in the order the roadmap takes them:

1. **Read back the control word** over the data port to confirm bits stick.
2. **Write pixels from software.** The whole frame buffer is CPU-visible, so a
   test pattern is a nested loop away.
3. **Trigger the Laplacian.** Done in the current firmware: control-word bit 0
   is a one-shot start pulse decoded by the bridge FSM (`lstart_q`) and pulsed
   into the streaming Laplacian master; the boot program writes it together with
   the VGA enable (bit 16). The stream keeps producing frames once a producer
   feeds its `in_*` inputs.
4. **UART output.** Once the PS/PL UART question is settled, small
   register-level helpers are enough to print status.

Anything beyond that (camera capture, streaming source integration) changes the
datapath, not just the program; see the [Roadmap](roadmap.md).
