"""Check the writer's row references with an independent zlib decoder."""
from pathlib import Path
import sys

from png_writer_validate import decode


def check(folder):
    for width in (1, 2, 3, 7, 15, 23, 33, 63, 127, 256, 511, 768, 1024,
                  2047, 2048, 3072, 4096, 6144, 8191, 8192):
        data = (folder / f"lines-{width}.png").read_bytes()
        expected = bytearray()
        for y in range(18):
            expected.append(0)
            seed = 1 + y // 9
            for x in range(width):
                seed = (1664525 * seed + 1013904223) & 0xFFFFFFFF
                value = 0x212132FF if y == 7 and x == width // 2 else seed | 1
                expected.extend(value.to_bytes(4, "big"))
        assert decode(data, width, 18) == expected, width
    print("Verified scanline copies with Python zlib at 20 widths")


if __name__ == "__main__":
    check(Path(sys.argv[1]))
