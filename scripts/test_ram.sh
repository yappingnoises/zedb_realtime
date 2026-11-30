#!/usr/bin/env bash
# Wishbone RAM RTL smoke test (Icarus Verilog).
#
# Checks acknowledgement, full-word writes, byte enables, and address decoding
# in RevisionControl/Sources/RTL/wb_ram.v.
set -euo pipefail

root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
src="$root/RevisionControl/Sources"
build_dir="$(mktemp -d)"
trap 'rm -rf "$build_dir"' EXIT

env -u LD_LIBRARY_PATH iverilog -g2012 -o "$build_dir/tb_wb_ram" \
  "$src/RTL/wb_ram.v" \
  "$src/Simulation/tb_wb_ram.v"
env -u LD_LIBRARY_PATH vvp "$build_dir/tb_wb_ram"
