#!/usr/bin/env python3
"""Convert a raw little-endian RV32 binary into a $readmemh image.

One 32-bit word per line, MSB-first hex, padded with NOP (0x00000013) up to
the requested depth so that stray instruction fetches stay harmless.
"""
import sys

NOP = 0x00000013


def main() -> int:
    if len(sys.argv) != 4:
        print("usage: bin2hex32.py <input.bin> <output.hex> <depth-words>", file=sys.stderr)
        return 2
    src, dst, depth = sys.argv[1], sys.argv[2], int(sys.argv[3])
    data = open(src, "rb").read()
    if len(data) % 4:
        data += b"\x00" * (4 - len(data) % 4)
    words = [int.from_bytes(data[i:i + 4], "little") for i in range(0, len(data), 4)]
    if len(words) > depth:
        print(f"error: firmware is {len(words)} words, memory is {depth}", file=sys.stderr)
        return 1
    words += [NOP] * (depth - len(words))
    with open(dst, "w") as f:
        for w in words:
            f.write(f"{w:08x}\n")
    print(f"{dst}: {len(words)} words ({len(data)} bytes of code)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
