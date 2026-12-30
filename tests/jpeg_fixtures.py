"""Synthetic baseline and progressive JPEGs. No external image packages or binary assets."""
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
    return bits+"011"*wave+"00"


def packed(bits):
    bits += "1"*(-len(bits) % 8)
    return bytes(int(bits[i:i+8], 2) for i in range(0, len(bits), 8)).replace(b"\xff", b"\xff\0")


def source(w, h, horizontal, vertical, count, restart, color_detail=False):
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
                    # Vary Cb across a row, Cr across a column. The first
                    # two zigzag coefficients form orthogonal cosine waves.
                    if color_detail:
                        dc += (x//(8*horizontal) % 3 if c == 1 else y//(8*vertical))*3
                    bits += block(dc-previous[c], c if color_detail else 0)
                    previous[c] = dc
    return image+packed(bits)+EOI


def band(ids, first=0, last=0, high=0, low=0):
    header = bytes([len(ids)])+b"".join(bytes([i, 0]) for i in ids)
    return segment(0xda, header+bytes([first, last, high*16+low]))


def scan_bits(units, restart):
    interval = restart or len(units)
    result = bytearray()
    for i in range(0, len(units), interval):
        if i:
            result.extend([255, 208+(i//interval-1) % 8])
        result.extend(packed("".join(units[i:i+interval])))
    return result


def progressive(w, h, horizontal, vertical, count, restart, color_detail=False):
    """Same samples as source(), split across DC and AC approximation scans."""
    image = SOI+QUANT+frame(w, h, horizontal*16+vertical, count).replace(b"\xff\xc0", b"\xff\xc2", 1)+TABLES
    if restart:
        image += segment(0xdd, struct.pack(">H", restart))
    ids = range(1, count+1)
    coarse, fine = [], []
    previous = [0]*3
    for y in range(0, h, 8*vertical):
        for x in range(0, w, 8*horizontal):
            if restart and not len(coarse) % restart:
                previous = [0]*3
            values = [(0, ((x//8+i)*13+(y//8+j)*17) % 192-96)
                      for j in range(vertical) for i in range(horizontal)]
            if count == 3:
                values += [(1, 24+(x//(8*horizontal) % 3)*3*color_detail),
                           (2, -10+y//(8*vertical)*3*color_detail)]
            bits = ""
            for c, dc in values:
                bits += block((dc >> 1)-previous[c], False)[:-2]
                previous[c] = dc >> 1
            coarse.append(bits)
            fine.append("".join(str(dc & 1) for _, dc in values))
    image += band(ids, low=1)+scan_bits(coarse, restart)
    # AC scans skip the frame's padded blocks, even with restart markers.
    blocks = ((w+7)//8)*((h+7)//8)
    image += band([1], 1, 63, low=1)+scan_bits(["00"]*blocks, restart)
    for c in range(1, count):
        wave = "011"*c if color_detail else ""
        image += band([c+1], 1, 63)+scan_bits([wave+"00"]*len(coarse), restart)
    image += band(ids, high=1)+scan_bits(fine, restart)
    return image+band([1], 1, 63, high=1)+scan_bits(["01100"]*blocks, restart)+EOI


def progressive_cases():
    for a, b, count in [(2,2,3), (1,2,3), (2,1,3), (1,1,3), (1,1,1)]:
        image = progressive(129, 67, a, b, count, 3, color_detail=True)
        for o in range(1, 9):
            yield SOI+exif(o)+image[2:], *expected(129, 67, count, o, a, b)
        yield image.replace(b"\xff\xd0", b"\xff\xd1", 1), 0, 0, b""

    # A 4:4:4 image needs six coefficient bytes per pixel, distinct from
    # the four-byte output budget. Both images fit in six output tiles.
    for w in (128, 129):
        image = progressive(w, 128, 1, 1, 3, 0, color_detail=True)
        if w == 128:
            yield image, *expected(w, 128, 3, 1)
        else:
            yield image, 0, 0, b""

    # Two opposite waves. A single end-of-band run refines both amplitudes
    # from ±2 to ±3, consuming one correction bit from each block.
    ac = b"\x10"+bytes([0, 3])+bytes(14)+bytes([0, 1, 0x10])
    head = SOI+QUANT+frame(16, 8, 17, 1).replace(b"\xff\xc0", b"\xff\xc2")+segment(0xc4, DC+ac)
    dc = band([1])+packed("0000"*2)
    first = band([1], 1, 63, low=1)+packed("01100"+"01000")
    refine = band([1], 1, 63, high=1)
    image = head+dc+first+refine+packed("10011")+EOI
    row = bytearray()
    for sign in (1, -1):
        for x in range(8):
            level = 128+round(sign*3*math.sqrt(2)*math.cos((2*x+1)*math.pi/16))
            row.extend([level]*3+[255])
    yield image, 16, 8, row*8
    for cut in range(len(image)):
        yield image[:cut], 0, 0, b""
    # One DC plus 63 separate AC scans reaches the reader's limit.
    bands = b"".join(band([1], i, i, low=1)+packed("100") for i in range(1, 64))
    yield head+dc+bands+EOI, 16, 8, b"\x80\x80\x80\xff"*128
    yield head+dc+bands+refine+packed("100")+EOI, 0, 0, b""
    # A constant block exactly halfway between levels rounds up.
    half = head.replace(QUANT, segment(0xdb, b"\0"+bytes([4])*64))
    yield half+band([1])+packed("00010"+"0000")+EOI, 16, 8, b"\x80\x80\x80\xff"*128

    # Refinement skips sixteen *zero* coefficients, correcting an existing
    # one on the way. Insert k=19 after correcting k=18 in the same block.
    part = frame(8, 8, 17, 1).replace(b"\xff\xc0", b"\xff\xc2")
    mixed = SOI+QUANT+part+TABLES+band([1])+packed("0000")
    mixed += band([1], 1, 63, low=1)+packed("011"+"10"+"010"+"00")
    mixed += refine+packed("10"+"1"+"011"+"1"+"00")+EOI
    pixels = bytearray()
    for y in range(8):
        for x in range(8):
            u, v = (2*x+1)*math.pi/16, (2*y+1)*math.pi/16
            delta = (3*math.sqrt(2)*math.cos(u)-6*math.cos(2*u)*math.cos(3*v)
                     +2*math.cos(u)*math.cos(4*v))
            pixels.extend([128+round(delta)]*3+[255])
    yield mixed, 8, 8, pixels

    # One DC scan per component. 3x3 luma blocks must not be rounded up
    # to the 4x4 luma grid of an interleaved scan.
    part = frame(19, 17, 34, 3).replace(b"\xff\xc0", b"\xff\xc2")
    separate = SOI+QUANT+part+TABLES+band([1])+packed("00011"*9)
    for c in (2, 3):
        separate += band([c])+packed("0000"*4)
    pixels = b"".join(bytes([129+y//8*3+x//8]*3+[255]) for y in range(17) for x in range(19))
    yield separate+EOI, 19, 17, pixels

    for scans in [
            first, dc*2, dc+first*2, dc+refine+packed("100"),
            dc+first+refine+packed("10111"), dc+first+band([1], 1, 63, 2, 1)+packed("10011"),
            dc+band([1], 0, 1)+packed("0000"), dc+band([1], 1, 64)+packed("0000"),
            dc+band([1], 3, 2)+packed("0000"), dc+band([1], 1, 63, 1, 1)+packed("0000"),
            dc+band([1], 1, 63, low=14)+packed("0000"), dc+band([2], 1, 63)+packed("0000"),
            dc+first+segment(0xc4, ac[:-2]+b"\x02\x10")+refine+packed("011100"*2),
            dc+segment(0xdd, b"\0\1")+band([1], 1, 63)+packed("100")+b"\xff\xd0"+packed("00"),
            dc+QUANT, dc+exif(6), dc+b"\xff\xd0"]:
        yield head+scans+EOI, 0, 0, b""
    color = head.replace(frame(16, 8, 17, 1)[2:], frame(16, 8, 17, 3)[2:])
    yield color+dc+EOI, 0, 0, b""


def expected(w, h, count, o, horizontal=1, vertical=1):
    def wave(i):
        return math.sqrt(2)*math.cos((2*(i % 8)+1)*math.pi/16)

    def rgb(x, y):
        dc = ((x//8)*13+(y//8)*17) % 192-96
        level = 128+dc+round(wave(x))
        channels = (level,)*3
        if count == 3:
            u, v = x//horizontal, y//vertical
            cb = 24+(u//8 % 3)*3+round(wave(u))
            cr = -10+(v//8)*3+round(wave(u)+wave(v))
            channels = (level+round(1.402*cr), level-round(.344136*cb+.714136*cr),
                        level+round(1.772*cb))
        return bytes(min(255, max(0, c)) for c in channels)+b"\xff"

    rows = [[rgb(x, y) for x in range(w)] for y in range(h)]
    if o >= 5:
        rows = list(zip(*rows))
    if o in (2, 3, 6, 7):
        rows = [row[::-1] for row in rows]
    if o in (3, 4, 7, 8):
        rows.reverse()
    return len(rows[0]), len(rows), b"".join(b"".join(row) for row in rows)


def srgb_bytes(function=4, copyright_text="Test"):
    """Construct a v4 display profile with a shared parametric curve."""
    def xyz(x, y, z):
        return struct.pack(">4s4x3I", b"XYZ ", x, y, z)

    def label(text):
        value = text.encode("utf-16be")
        return struct.pack(">4s4xII4sII", b"mluc", 1, 12, b"enUS", len(value), 28)+value

    white = xyz(63190, 65536, 54061)
    parameters = [2.4, 1/1.055, .055/1.055, 1/12.92, .04045]
    curve = struct.pack(">4s4xH2x5I", b"para", function, *(round(65536*p) for p in parameters))
    if function == 4:
        curve += bytes(8)
    tags = [(b"desc", label("sRGB")), (b"rXYZ", xyz(28578, 14581, 912)),
            (b"gXYZ", xyz(25241, 46981, 6362)), (b"bXYZ", xyz(9376, 3972, 46799)),
            (b"wtpt", white), (b"rTRC", curve), (b"gTRC", curve), (b"bTRC", curve),
            (b"cprt", label(copyright_text))]
    header = bytearray(132+12*len(tags))
    header[8:24] = b"\x04\x30\0\0mntrRGB XYZ "
    header[36:40] = b"acsp"
    header[68:80] = white[8:]
    struct.pack_into(">I", header, 128, len(tags))
    positions = {}
    for i, (name, data) in enumerate(tags):
        if data not in positions:
            positions[data] = len(header)
            header.extend(data)
        struct.pack_into(">4sII", header, 132+12*i, name, positions[data], len(data))
    struct.pack_into(">I", header, 0, len(header))
    return bytes(header)


def profile(function=4):
    return segment(0xe2, b"ICC_PROFILE\0\1\1"+srgb_bytes(function))


def profile_cases():
    color = QUANT+frame(8, 8, 17, 3)+TABLES+scan(3)+packed(block(0, False)*3)+EOI
    for function in (3, 4):
        yield SOI+profile(function)+color, 8, 8, b"\x80\x80\x80\xff"*64
    icc = profile()
    yield SOI+icc+source(8, 8, 1, 1, 1, 0)[2:], 0, 0, b""
    yield SOI+icc+icc+color, 0, 0, b""
    # Keep the "sRGB" name even when the primaries or curves disagree.
    for offset in [15, 16, 17, 18, 26, 30, 54, 86, 146, 154, 158,
                   icc.index(b"para")+9, icc.index(b"para")+12,
                   icc.index(b"para")+32, icc.index(b"XYZ ", 260)+8]:
        bad = bytearray(icc)
        bad[offset] ^= 1
        yield SOI+bad+color, 0, 0, b""
    base = 18  # segment header, signature, sequence and count
    for offset in [236, 240+4, len(icc)-base-32, 0xfffffffc]:
        bad = bytearray(icc)
        struct.pack_into(">I", bad, bad.index(b"cprt")+4, offset)
        yield SOI+bad+color, 0, 0, b""
    # Split one channel from the shared curve, then change its gamma.
    for channel in (b"rTRC", b"gTRC", b"bTRC"):
        separate = bytearray(icc)
        pos = separate.index(b"para")
        struct.pack_into(">I", separate, separate.index(channel)+4, len(icc)-base)
        separate.extend(icc[pos:pos+40])
        struct.pack_into(">H", separate, 2, len(separate)-2)
        struct.pack_into(">I", separate, base, len(separate)-base)
        yield SOI+separate+color, 8, 8, b"\x80\x80\x80\xff"*64
        separate[-28] ^= 1
        yield SOI+separate+color, 0, 0, b""
    for name in [b"gXYZ", b"A2B0"]:
        yield SOI+icc.replace(b"rXYZ", name)+color, 0, 0, b""


def frequencies():
    """One block per frequency pair. Check all 63 AC basis images."""
    # Walk alternating diagonals independently of the decoder's zigzag table.
    order = []
    for diagonal in range(15):
        row = [(u, diagonal-u) for u in range(8) if 0 <= diagonal-u < 8]
        order.extend(row if diagonal % 2 == 0 else reversed(row))

    def weight(u, x):
        return math.cos((2*x+1)*u*math.pi/16)/2 if u else math.sqrt(.125)

    ac = b"\x10"+bytes(4)+bytes([18])+bytes(11)+bytes([0, 240]+[16*i+3 for i in range(16)])
    bits = ""
    pixels = bytearray(64*64*4)
    for v in range(8):
        for u in range(8):
            pos = order.index((u, v))
            amplitude = (7 if pos % 2 else -7) if pos else 0
            bits += "0000"  # zero DC
            if pos:
                runs, skip = divmod(pos-1, 16)
                bits += "00001"*runs+f"{2+skip:05b}"+("111" if amplitude > 0 else "000")
            if pos != 63:
                bits += "00000"
            for y in range(8):
                for x in range(8):
                    level = 128+round(8*amplitude*weight(u, x)*weight(v, y))
                    i = 4*((v*8+y)*64+u*8+x)
                    pixels[i:i+4] = bytes([level]*3+[255])
    data = SOI+QUANT+frame(64, 64, 17, 1)+segment(0xc4, DC+ac)+scan(1)+packed(bits)+EOI
    return data, 64, 64, pixels


def fixtures():
    yield frequencies()
    yield from progressive_cases()
    yield from profile_cases()
    for a, b, count in [(2,2,3), (1,2,3), (2,1,3), (1,1,3), (1,1,1)]:
        image = source(129, 67, a, b, count, 3, color_detail=True)
        for orientation in range(1, 9):
            metadata = exif(orientation, "<" if orientation % 2 else ">")
            yield SOI+metadata+image[2:], *expected(129, 67, count, orientation, a, b)
    yield source(7, 5, 1, 1, 1, 0), *expected(7, 5, 1, 1)
    plain = source(8, 8, 1, 1, 1, 0)
    # Exercise both sides of the eight-bit shortcut, including
    # replacement of an existing table with a longer canonical code.
    for length in (1, 7, 8, 9, 15, 16):
        counts = bytes(length-1)+b"\x01"+bytes(16-length)
        tables = segment(0xc4, b"\0"+counts+b"\0\x10"+counts+b"\0")
        head = SOI+QUANT+frame(8, 8, 17, 1)+TABLES+tables+scan(1)
        yield head+packed("0"*(2*length))+EOI, 8, 8, b"\x80\x80\x80\xff"*64
        yield head+packed("0"*(2*length-1)+"1")+EOI, 0, 0, b""
        yield head+packed("0"*(2*length))+b"\0"+EOI, 0, 0, b""
    # The last bit of the EOB code (01) and seven pad bits form FF.
    # Decode the stuffed zero before a restart and before a fill byte.
    dc = b"\0"+bytes(4)+b"\x01"+bytes(11)+b"\x02"
    ac = b"\x10\0\x02"+bytes(14)+b"\x01\0"
    head = (SOI+QUANT+frame(16, 8, 17, 1)+segment(0xc4, dc+ac)
            +segment(0xdd, b"\0\1")+scan(1))
    unit = packed("00000"+"11"+"01")
    assert unit == b"\x06\xff\0"
    data = head+unit+b"\xff\xd0"+unit+b"\xff"+EOI
    yield data, 16, 8, b"\x83\x83\x83\xff"*128
    yield data.replace(unit, unit[:-1], 1), 0, 0, b""
    yield data.replace(unit, b"\x06\xfe", 1), 0, 0, b""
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
