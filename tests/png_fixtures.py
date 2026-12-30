"""Independent PNG producer and decoded samples for the portable image reader."""
import struct
import sys
import zlib

from jpeg_fixtures import srgb_bytes


SIGNATURE = b"\x89PNG\r\n\x1a\n"


def chunk(tag, data=b""):
    return struct.pack(">I", len(data))+tag+data+struct.pack(">I", zlib.crc32(tag+data))


def header(width, height, depth=8, color=6, interlace=0):
    return SIGNATURE+chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, depth, color, 0, 0, interlace))


def filtered(rows, stride):
    prev = bytes(len(rows[0]))
    for y, row in enumerate(rows):
        kind = y % 5
        yield kind
        for x, value in enumerate(row):
            left = row[x-stride] if x >= stride else 0
            above = prev[x]
            corner = prev[x-stride] if x >= stride else 0
            prediction = left+above-corner
            paeth = min((left, above, corner), key=lambda v: abs(prediction-v))
            base = (0, left, above, (left+above)//2, paeth)[kind]
            yield (value-base) & 255
        prev = row


def profile_cases():
    start = header(2, 1)
    rgba = bytes.fromhex("2143650098badc80")
    end = chunk(b"IEND")
    pixels = chunk(b"IDAT", zlib.compress(b"\0"+rgba))

    def icc(payload, name=b"Display RGB"):
        return chunk(b"iCCP", name+b"\0\0"+payload)

    raw = srgb_bytes()
    profile = zlib.compress(raw)
    tag = icc(profile)
    # A long text tag can fit the decoded limit yet exceed the input
    # limit with uncompressed deflate blocks.
    at_limit = srgb_bytes(copyright_text="x"*((65536-len(raw))//2+4))
    assert len(at_limit) == 65536
    yield start+icc(zlib.compress(at_limit))+pixels+end, 2, 1, rgba
    yield start+icc(zlib.compress(at_limit, 0))+pixels+end, 0, 0, b""
    for method in (0, 1, 9):
        yield start+icc(zlib.compress(raw, method))+pixels+end, 2, 1, rgba
    yield start+icc(zlib.compress(srgb_bytes(3)), b"\xff"*79)+pixels+end, 2, 1, rgba
    yield (header(2, 1, 8, 2)+tag+chunk(b"IDAT", zlib.compress(b"\0abcdef"))+end,
           2, 1, b"abc\xffdef\xff")
    palette = chunk(b"PLTE", b"abcdef")
    index = header(2, 1, 1, 3)
    samples = chunk(b"IDAT", zlib.compress(b"\0\x40"))
    yield index+tag+palette+samples+end, 2, 1, b"abc\xffdef\xff"
    yield index+palette+tag+samples+end, 0, 0, b""
    for color, stride in ((0, 1), (4, 2)):
        body = chunk(b"IDAT", zlib.compress(bytes(1+2*stride)))
        yield header(2, 1, 8, color)+tag+body+end, 0, 0, b""
    for name in (b"", b" leading", b"trailing ", b"two  spaces", b"\x1f", b"\x7f", b"\xa0", b"a"*80):
        yield start+icc(profile, name)+pixels+end, 0, 0, b""
    srgb = chunk(b"sRGB", b"\0")
    for meta in (tag*2, tag+srgb, srgb+tag, chunk(b"iCCP", b"RGB\0\1"+profile),
                 tag[:-1]+bytes([tag[-1]^1]), chunk(b"iCCP", b"RGB")):
        yield start+meta+pixels+end, 0, 0, b""
    yield start+pixels+tag+end, 0, 0, b""
    for payload in (profile[:-1], profile+b"!", profile+profile, profile[:-1]+bytes([profile[-1]^1]),
                    zlib.compress(raw+b"!"), zlib.compress(raw[:-1]), zlib.compress(raw.replace(b"para", b"curv")),
                    zlib.compress(raw.replace(b"rXYZ", b"ABCD")), zlib.compress(b"\xff"*4),
                    zlib.compress(bytes(4)), zlib.compress(struct.pack(">I", 65540)+bytes(65536))):
        yield start+icc(payload)+pixels+end, 0, 0, b""


def fixtures():
    width, height = 129, 67
    for color, channels in ((0, 1), (2, 3), (4, 2), (6, 4)):
        rows, result = [], bytearray()
        for y in range(height):
            row = bytearray()
            for x in range(width):
                r, g, b, a = (x*9+y) & 255, (y*8-x) & 255, x ^ y, (y*64+x*16) & 255
                if color in (0, 4):
                    g = b = r
                if color in (0, 2):
                    a = 0 if (r, g, b) == (0, 0, 0) else 255
                row.extend({0: [r], 2: [r, g, b], 4: [r, a], 6: [r, g, b, a]}[color])
                result.extend([r, g, b, a])
            rows.append(row)
        prefix = header(width, height, 8, color)+chunk(b"sRGB", b"\x00")
        if color in (0, 2):
            prefix += chunk(b"tRNS", bytes(2*channels))
        stream = zlib.compress(bytes(filtered(rows, channels)))
        encoded = prefix+chunk(b"IDAT")+b"".join(chunk(b"IDAT", stream[i:i+19])
                                                  for i in range(0, len(stream), 19))
        yield encoded+chunk(b"IDAT")+chunk(b"tEXt", b"Title\x00Test")+chunk(b"IEND"), width, height, result

    for depth in (1, 2, 4, 8):
        n = 1 << depth
        for color in (0, 3):
            prefix = header(13, 5, depth, color)
            palette = [bytes([i, 255-i, 204]) for i in range(n)]
            if color == 3:
                prefix += chunk(b"PLTE", b"".join(palette))+chunk(b"tRNS", b"\0\x81")
            else:
                prefix += chunk(b"tRNS", b"\0\1")
            rows, result = [], bytearray()
            for y in range(5):
                row = bytearray((13*depth+7)//8)
                for x in range(13):
                    sample = (x+y*13) % n
                    bit = x*depth
                    row[bit//8] |= sample << (8-depth-bit%8)
                    if color == 3:
                        result.extend(palette[sample]+bytes([(0, 129)[sample] if sample < 2 else 255]))
                    else:
                        result.extend([sample*255//(n-1)]*3+[0 if sample == 1 else 255])
                rows.append(row)
            yield prefix+chunk(b"IDAT", zlib.compress(bytes(filtered(rows, 1))))+chunk(b"IEND"), 13, 5, result

    yield from profile_cases()

    start = header(1, 1)
    data = zlib.compress(bytes(5))
    tail = chunk(b"IDAT", data)+chunk(b"IEND")
    blank = start+tail
    yield blank, 1, 1, bytes(4)
    for n in range(len(blank)):
        yield blank[:n], 0, 0, b""
    for i in range(len(blank)):
        corrupt = bytearray(blank)
        corrupt[i] ^= 1
        yield corrupt, 0, 0, b""
    for meta in (chunk(b"iCCP"), chunk(b"gAMA", bytes(4)), chunk(b"cICP"), chunk(b"acTL"),
                 chunk(b"eXIf"), chunk(b"tRNS"), chunk(b"TEST"), chunk(b"teSt")+chunk(b"IHDR"),
                 chunk(b"PLTE", bytes(2)), chunk(b"sRGB", b"\x04"), chunk(b"sRGB", b"\0")*2):
        yield start+meta+tail, 0, 0, b""
    for malformed in (header(0, 1)+tail, header(8192, 8192)+tail, header(1, 1, 16)+tail,
                      header(1, 1, interlace=1)+tail, blank+b"!", start+tail+tail,
                      header(1, 1, 8, 3)+chunk(b"IDAT", zlib.compress(bytes(2)))+chunk(b"IEND"),
                      start+chunk(b"IDAT", data[:4])+chunk(b"tEXt")+chunk(b"IDAT", data[4:])+chunk(b"IEND"),
                      start+chunk(b"IDAT", data+b"!")+chunk(b"IEND"),
                      start+chunk(b"IDAT", zlib.compress(b"\x05"+bytes(4)))+chunk(b"IEND")):
        yield malformed, 0, 0, b""


with open(sys.argv[1], "wb") as output:
    for file, w, h, rgba in fixtures():
        assert len(rgba) == 4*w*h
        output.write(struct.pack("<III", len(file), w, h))
        output.write(file)
        output.write(rgba)
