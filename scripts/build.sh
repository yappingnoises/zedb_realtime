#!/usr/bin/env bash
# Build the Zedboard image-processing SoC.
#
#   ./scripts/build.sh synth                # recreate project (if needed), synthesize, write reports
#   ./scripts/build.sh impl                 # additionally place, route, and write the bitstream
#   ./scripts/build.sh image <img.png>      # image -> frame buffer -> full synth+impl -> bitstream
#   ./scripts/build.sh webcam [src]         # webcam/image -> replay ROM + preload -> bitstream
#
# `image` converts a 256x256 grayscale image into the frame-buffer memory
# initialization file (RevisionControl/Sources/Data/cameraman.mem), then runs the
# complete synthesis + implementation flow, producing build/SOC_top.bit that
# displays that image once programmed onto the Zedboard.
#
# `webcam` (USB-webcam replay branch) captures a frame from /dev/video0, an
# image, or a video file, writes both the packed replay ROM
# (webcam_source.mem) and the frame-buffer preload, then builds the bitstream.
# The filtered webcam frame is then streamed into the VGA path continuously.
#
# The Vivado project is recreated from RevisionControl/Scripts/build.tcl when
# Top.xpr is absent, so a clean checkout builds without any binary project data.
set -euo pipefail

root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"

usage() {
  printf 'Usage: %s [synth|impl|image <img>|webcam [image|video|device]]\n' "$0" >&2
  exit 2
}

mode="${1:-synth}"
image=""
webcam_src=""

case "$mode" in
  synth|impl) ;;
  image)
    if [[ $# -lt 2 || -z "${2:-}" ]]; then
      usage
    fi
    image="$2"
    ;;
  webcam)
    if [[ $# -ge 2 && -n "${2:-}" ]]; then
      webcam_src="$2"
    fi
    ;;
  *)
    usage
    ;;
esac

if [[ -n "$image" ]]; then
  if [[ ! -f "$image" ]]; then
    printf 'error: image file not found: %s\n' "$image" >&2
    exit 2
  fi
  printf 'Generating frame buffer from %s\n' "$image"
  python3 "$root/scripts/image_to_mem.py" "$image" \
    "$root/RevisionControl/Sources/Data/cameraman.mem"
  printf 'Frame buffer written to %s\n' "$root/RevisionControl/Sources/Data/cameraman.mem"
  mode="impl"
fi

if [[ "$mode" == "webcam" ]]; then
  if [[ -n "$webcam_src" ]]; then
    if [[ -f "$webcam_src" ]]; then
      python3 "$root/scripts/webcam_capture.py" --input "$webcam_src"
    else
      python3 "$root/scripts/webcam_capture.py" --device "$webcam_src"
    fi
  else
    python3 "$root/scripts/webcam_capture.py"
  fi
  mode="impl"
fi

cd "$root"
vivado -mode batch -nojournal -nolog -notrace \
  -source "$root/scripts/vivado_flow.tcl" \
  -tclargs "$mode"
