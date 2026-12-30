"""Synthetic baseline JPEGs. No external image packages or binary assets."""
import math
import struct
import sys


def segment(marker, data):
    return b"\xff"+bytes([marker])+struct.pack(">H", len(data)+2)+data


def exif(orientation, endian="<", color=1):
    tag = b"II" if endian == "<" else b"MM"
    header = tag+struct.pack(endian+"HIH", 42, 8, 2)
    view = struct.pack(endian+"HHIHH", 274, 3, 1, orientation, 0)
    sub = struct.pack(endian+"HHIII", 34665, 4, 1, 38, 0)
    space = struct.pack(endian+"HHHIHHI", 1, 40961, 3, 1, color, 0, 0)
    return segment(0xe1, b"Exif\0\0"+header+view+sub+space)


SOI = b"\xff\xd8"
EOI = b"\xff\xd9"
QUANT = segment(0xdb, b"\0"+bytes([8])*64)
# Canonical four-bit category codes for DC. AC has 00 (end),
# 01 (one nonzero coefficient) and 10 (skip sixteen zeros).
DC = b"\0"+bytes([0, 0, 0, 12])+bytes(12)+bytes(range(12))
AC = b"\x10"+bytes([0, 3])+bytes(14)+bytes([0, 1, 240])
TABLES = segment(0xc4, DC+AC)


def frame(w, h, rate, count):
    channels = bytes([1, rate, 0])+b"\x02\x11\0\x03\x11\0"*(count == 3)
    return segment(0xc0, struct.pack(">BHHB", 8, h, w, count)+channels)


def scan(count):
    return segment(0xda, bytes([count, 1, 0])+b"\x02\0\x03\0"*(count == 3)+b"\0\x3f\0")


def block(delta, wave):
    n = abs(delta).bit_length()
    bits = f"{n:04b}"
    if n:
        bits += format(delta if delta > 0 else delta+(1 << n)-1, f"0{n}b")
    return bits+("011" if wave else "")+"00"


def packed(bits):
    bits += "1"*(-len(bits) % 8)
    return bytes(int(bits[i:i+8], 2) for i in range(0, len(bits), 8)).replace(b"\xff", b"\xff\0")


def source(w, h, horizontal, vertical, count, restart):
    image = SOI+QUANT+frame(w, h, horizontal*16+vertical, count)+TABLES
    if restart:
        image += segment(0xdd, struct.pack(">H", restart))
    image += scan(count)
    bits = ""
    index = 0
    previous = [0]*3
    for y in range(0, h, 8*vertical):
        for x in range(0, w, 8*horizontal):
            if restart and index and not index % restart:
                image += packed(bits)+bytes([255, 208+(index//restart-1) % 8])
                previous = [0]*3
                bits = ""
            index += 1
            for j in range(vertical):
                for i in range(horizontal):
                    dc = ((x//8+i)*13+(y//8+j)*17) % 192-96
                    bits += block(dc-previous[0], True)
                    previous[0] = dc
            if count == 3:
                for c, dc in [(1, 24), (2, -10)]:
                    bits += block(dc-previous[c], False)
                    previous[c] = dc
    return image+packed(bits)+EOI


def expected(w, h, count, o):
    def rgb(x, y):
        dc = ((x//8)*13+(y//8)*17) % 192-96
        level = 128+dc+round(math.sqrt(2)*math.cos((2*(x % 8)+1)*math.pi/16))
        channels = (level-14, level-1, level+43) if count == 3 else (level,)*3
        return bytes(min(255, max(0, c)) for c in channels)+b"\xff"

    rows = [[rgb(x, y) for x in range(w)] for y in range(h)]
    if o >= 5:
        rows = list(zip(*rows))
    if o in (2, 3, 6, 7):
        rows = [row[::-1] for row in rows]
    if o in (3, 4, 7, 8):
        rows.reverse()
    return len(rows[0]), len(rows), b"".join(b"".join(row) for row in rows)


def fixtures():
    for a, b, count in [(2,2,3), (1,2,3), (2,1,3), (1,1,3), (1,1,1)]:
        image = source(129, 67, a, b, count, 3)
        for orientation in range(1, 9):
            metadata = exif(orientation, "<" if orientation % 2 else ">")
            yield SOI+metadata+image[2:], *expected(129, 67, count, orientation)
    yield source(7, 5, 1, 1, 1, 0), *expected(7, 5, 1, 1)
    plain = source(8, 8, 1, 1, 1, 0)
    for cut in range(len(plain)):
        yield plain[:cut], 0, 0, b""
    for meta in [exif(0), exif(9), exif(1)*2, exif(1, color=65535),
                 segment(0xe1, b"Exif\0\0MM\0*\xff\xff\xff\xff"),
                 segment(0xe2, b"ICC_PROFILE\0"), segment(0xee, b"Adobe"+bytes(7)),
                 segment(0xdb, bytes(65)), segment(0xc4, bytes(17)),
                 segment(0xc4, b"\0\x02"+bytes(17)), segment(0xc4, DC+AC[:-1]),
                 segment(0xdd, b"\0"), b"\xff\xe0\0\1"]:
        yield SOI+meta+plain[2:], 0, 0, b""
    for bad in [plain+b"!", plain.replace(QUANT, b""), plain.replace(TABLES, b""),
                plain.replace(b"\xff\xc0", b"\xff\xc2"), plain.replace(scan(1), scan(3)),
                plain.replace(frame(8, 8, 17, 1), frame(32768, 32768, 17, 1)),
                plain.replace(frame(8, 8, 17, 1), frame(8, 8, 0, 1)),
                image.replace(b"\xff\xd0", b"\xff\xd1", 1),
                plain[:-4]+packed("0000"+"10"*4)+EOI, plain[:-4]+b"\xff\x00"+EOI,
                plain[:-4]+packed(block(1024, False))+EOI, plain[:-4]+b"\x00"+EOI]:
        yield bad, 0, 0, b""


if __name__ == "__main__":
    with open(sys.argv[1], "wb") as output:
        for image, width, height, pixels in fixtures():
            assert len(pixels) == width*height*4
            output.write(struct.pack("<III", len(image), width, height))
            output.write(image)
            output.write(pixels)
