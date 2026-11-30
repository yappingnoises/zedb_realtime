#!/usr/bin/env python3
"""Shared frame-buffer memory-image formats for the Zedboard SoC.

Two on-board consumers read 8-bit pixels out of memory:

* the VGA scan-out master reads the frame buffer as **one pixel per 32-bit
  word** (32 bpp mode); the pixel is the low byte and scripts replicate it in
  every byte lane so byte-enable writes stay coherent;
* the webcam replay source reads its source frame from a small ROM stored as
  **four pixels per 32-bit word** (little-endian byte lanes), which keeps a
  256x256 frame at 16384 words instead of a full 64K-word frame buffer.
"""

from pathlib import Path
from typing import Iterable

from PIL import Image

FRAME_SIZE = 256
FRAME_PIXELS = FRAME_SIZE * FRAME_SIZE


def load_square_gray(path: str | Path, size: int = FRAME_SIZE) -> list[int]:
    """Load an image, centre-crop it to a square and resize to size x size."""
    image = Image.open(path).convert("L")
    width, height = image.size
    side = min(width, height)
    left = (width - side) // 2
    top = (height - side) // 2
    image = image.crop((left, top, left + side, top + side))
    if image.size != (size, size):
        image = image.resize((size, size), Image.LANCZOS)
    return list(image.tobytes())


def pack_framebuffer(pixels: Iterable[int], size: int = FRAME_SIZE) -> list[str]:
    """One pixel per word, replicated across the four byte lanes."""
    words = ["00000000"] * (size * size)
    for index, pixel in enumerate(pixels):
        words[index] = f"{pixel:02x}" * 4
    return words


def pack_source(pixels: Iterable[int]) -> list[str]:
    """Four pixels per word, little-endian byte lanes (0x04030201 order)."""
    pixels = list(pixels)
    if len(pixels) % 4:
        raise ValueError("pixel count must be a multiple of 4")
    words = []
    for index in range(0, len(pixels), 4):
        word = (
            pixels[index]
            | (pixels[index + 1] << 8)
            | (pixels[index + 2] << 16)
            | (pixels[index + 3] << 24)
        )
        words.append(f"{word:08x}")
    return words


def write_mem(path: str | Path, words: list[str]) -> None:
    Path(path).write_text("\n".join(words) + "\n", encoding="ascii")
