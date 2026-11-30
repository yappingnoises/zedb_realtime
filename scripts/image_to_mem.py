#!/usr/bin/env python3
"""Convert a 256x256 grayscale image into the frame-buffer BRAM init file.

The VGA scan-out master runs in 32 bpp mode, i.e. one pixel per 32-bit word,
with the pixel value in the low byte.  Word ``row*256 + col`` holds pixel
``(row, col)``, so a 256x256 frame fills the 64K-word frame buffer exactly.
The output is the little-endian byte layout expected by ``$readmemh``.
"""

from pathlib import Path
import sys

from frame_formats import FRAME_PIXELS, load_square_gray, pack_framebuffer, write_mem


def main() -> None:
    if len(sys.argv) != 3:
        raise SystemExit(f"Usage: {sys.argv[0]} INPUT_IMAGE OUTPUT_MEM")

    pixels = load_square_gray(sys.argv[1])
    if len(pixels) != FRAME_PIXELS:
        raise SystemExit(f"Expected {FRAME_PIXELS} pixels, got {len(pixels)}")

    write_mem(Path(sys.argv[2]), pack_framebuffer(pixels))


if __name__ == "__main__":
    main()
