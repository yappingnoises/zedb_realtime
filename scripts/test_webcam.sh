#!/usr/bin/env bash
# Webcam replay-source RTL unit test (Icarus Verilog).
#
# Checks RevisionControl/Sources/RTL/webcam_replay_source.v: byte order inside
# the packed ROM words, row delimiters, one end-of-frame per frame, frame
# repetition and the inter-frame gap.
set -euo pipefail

root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
src="$root/RevisionControl/Sources"
build_dir="$(mktemp -d)"
trap 'rm -rf "$build_dir"' EXIT

env -u LD_LIBRARY_PATH iverilog -g2012 -o "$build_dir/tb_webcam_replay_source" \
  "$src/RTL/webcam_replay_source.v" \
  "$src/Simulation/tb_webcam_replay_source.v"
env -u LD_LIBRARY_PATH vvp "$build_dir/tb_webcam_replay_source"
