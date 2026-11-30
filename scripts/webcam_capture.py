#!/usr/bin/env python3
"""Capture a USB-webcam frame and turn it into the SoC's memory images.

This is the host-capture half of the USB-webcam branch:

* it grabs one frame from a V4L2 webcam (via ffmpeg) or reads a still image /
  video frame,
* centre-crops and resizes it to 256 x 256 grayscale,
* writes ``webcam_source.mem`` - the byte-packed ROM the on-board
  ``webcam_replay_source`` streams through the Laplacian pipeline, and
* optionally writes ``cameraman.mem`` - the frame-buffer preload, so the
  display shows the captured frame immediately after reset, before the
  filtered stream starts rewriting it.

Examples
--------
    # live USB webcam (default /dev/video0)
    ./scripts/webcam_capture.py

    # a still image or the first frame of a video file
    ./scripts/webcam_capture.py --input photo.jpg

    # deterministic frame, no camera or input file needed
    ./scripts/webcam_capture.py --test-pattern

    # then build the bitstream
    ./scripts/build.sh impl
"""

from __future__ import annotations

import argparse
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

from PIL import Image

from frame_formats import (
    FRAME_PIXELS,
    FRAME_SIZE,
    load_square_gray,
    pack_framebuffer,
    pack_source,
    write_mem,
)

ROOT = Path(__file__).resolve().parent.parent
DATA_DIR = ROOT / "RevisionControl" / "Sources" / "Data"


def grab_via_ffmpeg(source: str, frames: int, tmpdir: Path) -> Path:
    """Capture ``frames`` images from a V4L2 device or video file, keep the last."""
    ffmpeg = shutil.which("ffmpeg")
    if ffmpeg is None:
        raise SystemExit(
            "error: ffmpeg not found; install ffmpeg or pass --input <image>"
        )

    pattern = tmpdir / "frame_%03d.png"
    if source.startswith("/dev/"):
        cmd = [ffmpeg, "-loglevel", "error", "-f", "v4l2", "-i", source]
    else:
        cmd = [ffmpeg, "-loglevel", "error", "-i", source]
    cmd += ["-frames:v", str(frames), "-y", str(pattern)]

    subprocess.run(cmd, check=True)
    captured = sorted(tmpdir.glob("frame_*.png"))
    if not captured:
        raise SystemExit(f"error: ffmpeg produced no frame from {source}")
    return captured[-1]


def test_pattern() -> list[int]:
    """Deterministic 256x256 frame: diagonal gradient, grid and border."""
    pixels = []
    for y in range(FRAME_SIZE):
        for x in range(FRAME_SIZE):
            value = (x * 3 + y * 5) & 0xFF
            if x < 4 or y < 4 or x >= FRAME_SIZE - 4 or y >= FRAME_SIZE - 4:
                value = 255
            elif (x % 32 == 0) or (y % 32 == 0):
                value = 0
            pixels.append(value)
    return pixels


def parse_args(argv: list[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--device", default="/dev/video0",
                        help="V4L2 capture device (default: %(default)s)")
    parser.add_argument("--input", metavar="PATH",
                        help="still image or video file instead of a live device")
    parser.add_argument("--frames", type=int, default=5,
                        help="frames to grab before keeping the last (default: %(default)s)")
    parser.add_argument("--test-pattern", action="store_true",
                        help="generate a deterministic frame, ignore camera/input")
    parser.add_argument("--preview", metavar="PATH",
                        help="also save the 256x256 frame used as a PNG")
    parser.add_argument("--no-framebuffer", action="store_true",
                        help="do not update the cameraman.mem frame-buffer preload")
    parser.add_argument("--out-dir", default=str(DATA_DIR),
                        help="output directory (default: RevisionControl/Sources/Data)")
    return parser.parse_args(argv)


def main(argv: list[str]) -> int:
    args = parse_args(argv)
    out_dir = Path(args.out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)

    with tempfile.TemporaryDirectory() as tmp:
        tmpdir = Path(tmp)

        if args.test_pattern:
            pixels = test_pattern()
        elif args.input:
            source = Path(args.input)
            if not source.is_file():
                raise SystemExit(f"error: input file not found: {source}")
            try:
                pixels = load_square_gray(source)
            except (OSError, ValueError):
                # not a still image we can read - let ffmpeg extract a frame
                pixels = load_square_gray(grab_via_ffmpeg(str(source), args.frames, tmpdir))
        else:
            pixels = load_square_gray(grab_via_ffmpeg(args.device, args.frames, tmpdir))

    if len(pixels) != FRAME_PIXELS:
        raise SystemExit(f"error: expected {FRAME_PIXELS} pixels, got {len(pixels)}")

    source_mem = out_dir / "webcam_source.mem"
    write_mem(source_mem, pack_source(pixels))
    print(f"webcam source -> {source_mem}")

    if not args.no_framebuffer:
        fb_mem = out_dir / "cameraman.mem"
        write_mem(fb_mem, pack_framebuffer(pixels))
        print(f"frame-buffer preload -> {fb_mem}")

    if args.preview:
        image = Image.frombytes("L", (FRAME_SIZE, FRAME_SIZE), bytes(pixels))
        image.save(args.preview)
        print(f"preview -> {args.preview}")

    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
