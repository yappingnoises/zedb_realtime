#!/usr/bin/env bash
# Streaming Laplacian RTL unit test (Icarus Verilog).
#
# Streams a small frame through RevisionControl/Sources/RTL/stream_laplacian_top.v
# and checks the handshake, W*H output pixels, row/frame delimiters, the
# impulse response, and that every pixel reaches the frame buffer.
set -euo pipefail

root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
src="$root/RevisionControl/Sources"
build_dir="$(mktemp -d)"
trap 'rm -rf "$build_dir"' EXIT

env -u LD_LIBRARY_PATH iverilog -g2012 -o "$build_dir/tb_stream_laplacian" \
  "$src/RTL/stream_laplacian_top.v" \
  "$src/Simulation/tb_stream_laplacian.v"
env -u LD_LIBRARY_PATH vvp "$build_dir/tb_stream_laplacian"
