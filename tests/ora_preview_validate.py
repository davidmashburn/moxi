"""Compare every rendered sample against destination-driven box integration."""
from pathlib import Path
import sys

from png_writer_validate import decode


def page(x, y):
    blue = x < 295
    red = 111 <= x < 511 and y >= 22 and (x-111+y-22) % 3
    if red:
        return (128, 0, 128, 255) if blue else (255, 0, 0, 128)
    return (0, 0, 255, 255) if blue else (0, 0, 0, 0)


def overlaps(index, source, dest):
    left, right = index*source, (index+1)*source
    for i in range(left//dest, (right+dest-1)//dest):
        yield i, min(right, (i+1)*dest) - max(left, i*dest)


def thumbnail(x, y):
    mass = r = b = 0
    for sy, vy in overlaps(y, 257, 128):
        for sx, vx in overlaps(x, 513, 256):
            red, _, blue, alpha = page(sx, sy)
            weight = alpha*vx*vy
            mass += weight
            r += red*weight
            b += blue*weight
    area = 513*257
    a = (mass+area//2)//area
    if not a:
        return (0, 0, 0, 0)
    return ((r+mass//2)//mass, 0, (b+mass//2)//mass, a)


def check(path, width, height, sample):
    raw = decode(Path(path).read_bytes(), width, height)
    stride = width*4+1
    for y in range(height):
        assert raw[y*stride] == 0
        for x in range(width):
            start = y*stride+1+4*x
            expected = sample(x, y)
            actual = tuple(raw[start:start+4])
            assert actual == expected, (x, y, expected, actual)


if __name__ == "__main__":
    check(sys.argv[1], 513, 257, page)
    check(sys.argv[2], 256, 128, thumbnail)
    print("Verified merged page and area-weighted thumbnail pixel by pixel")
