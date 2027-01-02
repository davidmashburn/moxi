"""Check the writer's row references with an independent zlib decoder."""
from pathlib import Path
import sys

from png_writer_validate import decode


NONE = 0
UP = 2


def unfilter(data, width, height):
    raw = decode(data, width, height)
    stride = 1+4*width
    pixels = bytearray()
    kinds = []
    for start in range(0,len(raw),stride):
        kind = raw[start]
        assert kind == NONE or (kind == UP and start > 0)
        kinds.append(kind)
        row = raw[start+1:start+stride]
        if kind == UP:
            previous = pixels[-len(row):]
            row = bytes((a+b) & 255 for a,b in zip(row,previous,strict=True))
        pixels.extend(row)
    return pixels, kinds


def check_crop(folder, editable):
    path = folder / ("editable.png" if editable else "projected.png")
    pixels, kinds = unfilter(path.read_bytes(), 8195, 7)
    assert kinds == [NONE]+[UP]*5+[NONE], kinds
    expected = bytearray()
    for y in range(7):
        seed = 17
        for _ in range(8195):
            seed = (1664525 * seed + 1013904223) & 0xFFFFFFFF
            rgba = bytes((byte+y*step) & 255 for byte,step in
                         zip(seed.to_bytes(4,"big"), (184,123,62,1), strict=True))
            if y == 6:
                rgba = bytes.fromhex("abcdef00")
            expected.extend(rgba if editable or rgba[3] else bytes(4))
    assert pixels == expected


def check(folder):
    for width in (1, 2, 3, 7, 15, 23, 33, 63, 127, 256, 511, 768, 1024,
                  2047, 2048, 3072, 4096, 6144, 8191, 8192, 8193, 10239, 16384, 32768):
        data = (folder / f"lines-{width}.png").read_bytes()
        expected = bytearray()
        for y in range(18):
            seed = 1 + y // 9
            for x in range(width):
                seed = (1664525 * seed + 1013904223) & 0xFFFFFFFF
                value = 0x212132FF if y == 7 and x == width // 2 else seed | 1
                expected.extend(value.to_bytes(4, "big"))
        pixels, kinds = unfilter(data, width, 18)
        assert pixels == expected, width
        assert (UP in kinds) == (width >= 8192)
    white, filters = unfilter((folder / "white.png").read_bytes(), 4096, 1)
    assert white == b"\xff" * (4096*4) and filters == [NONE]
    check_crop(folder, False)
    check_crop(folder, True)
    print("Verified scanline copies with Python zlib at 24 widths and two cropped projections")


if __name__ == "__main__":
    check(Path(sys.argv[1]))
