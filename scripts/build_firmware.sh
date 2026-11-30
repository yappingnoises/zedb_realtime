#!/usr/bin/env bash
# Build the MicroBlaze V (RV32I) demo firmware and emit the $readmemh image
# consumed by axi4_lite_instr_slave.v.
#
# The generated firmware.hex is checked in under RevisionControl/Sources/Data
# so the hardware can be built and simulated without the RISC-V toolchain.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(dirname "$here")"
toolchain="${RISCV_TOOLCHAIN:-/home/toshi/riscv_toolchain/riscv64-unknown-elf-gcc-8.3.0-2019.08.0-x86_64-linux-ubuntu14/bin}"
cc="$toolchain/riscv64-unknown-elf-gcc"
objcopy="$toolchain/riscv64-unknown-elf-objcopy"
objdump="$toolchain/riscv64-unknown-elf-objdump"

depth="${FIRMWARE_DEPTH:-16384}"
out="$root/firmware"
data="$root/RevisionControl/Sources/Data"

mkdir -p "$out" "$data"

"$cc" -march=rv32i -mabi=ilp32 -nostdlib -nostartfiles -fno-pic \
      -Wl,-Ttext=0x0 -Wl,--no-relax -Wl,-e,_start \
      -o "$out/firmware.elf" "$root/firmware/firmware.S"

"$objcopy" -O binary "$out/firmware.elf" "$out/firmware.bin"
python3 "$here/bin2hex32.py" "$out/firmware.bin" "$data/firmware.hex" "$depth"

"$objdump" -d "$out/firmware.elf" | sed -n '1,40p'
