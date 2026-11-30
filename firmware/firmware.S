/* Minimal MicroBlaze V (RV32I) demo firmware.
 *
 * The 256x256 cameraman frame buffer is preloaded into the shared RAM through
 * cameraman.mem, so the CPU only has to:
 *   1. pulse the Laplacian master start (control bit 0) - one pass over the
 *      frame buffer, writing the filtered result back in place, and
 *   2. set bit 16 of the master-arbiter control word (VGA scan-out enable).
 *
 * Memory map (see SOC_top.sv):
 *   0x0000_0000  frame buffer base, 256x256 x 32-bit words (256 KiB)
 *   0x0004_0000  master-arbiter control word (outside the RAM)
 *
 * The control word write is handled locally by the AXI4-Lite -> Wishbone
 * bridge, so it never reaches the shared RAM. Writing 0x00010001 starts one
 * Laplacian pass (bit 0) and switches the VGA master on (bit 16) in a single
 * control write.
 */

    .section .text
    .globl  _start
_start:
    li      t0, 0x00040000      /* control word address            */
    li      t1, 0x00010001      /* bit 0: laplacian start, bit 16: VGA enable */
    sw      t1, 0(t0)           /* start one Laplacian pass + VGA on */
1:  j       1b                  /* done: park the core             */
