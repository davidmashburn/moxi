"""Check the layer structure and complete embedded image streams."""
import base64
import struct
import sys
import xml.etree.ElementTree as ET
import zlib

SVG = "{http://www.w3.org/2000/svg}"
HREF = "{http://www.w3.org/1999/xlink}href"
PREFIX = "data:image/png;base64,"


def samples(image, x, y, width, height):
    assert image.tag == SVG+"image"
    assert tuple(int(image.get(k)) for k in ("x", "y", "width", "height")) == (x, y, width, height)
    assert image.get("preserveAspectRatio") == "none"
    url = image.get(HREF)
    assert url.startswith(PREFIX)
    data = base64.b64decode(url[len(PREFIX):], validate=True)
    assert data[:8] == b"\x89PNG\r\n\x1a\n"
    assert data[16:29] == struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
    stream = bytearray()
    at = 8
    while at < len(data):
        size, tag = struct.unpack_from(">I4s", data, at)
        if tag == b"IDAT":
            stream.extend(data[at+8:at+8+size])
        at += 12+size
    assert at == len(data)
    return zlib.decompress(stream)


def check(mixed, sparse):
    root = ET.parse(mixed).getroot()
    assert [g.get("id") for g in root] == ["layer3", "layer2", "layer1"]
    assert root[0][0].tag == root[2][0].tag == SVG+"path"
    assert float(root[1].get("opacity")) == 0.53
    assert root[1].get("style") == "mix-blend-mode:multiply"
    assert len(list(root.iter(SVG+"image"))) == 1
    raw = samples(root[1][0], 0, 5, 128, 119)
    expected = bytearray()
    seed = 1
    for y in range(119):
        expected.append(0)
        for x in range(158):
            seed = (1664525*seed+1013904223) & 0xFFFFFFFF
            if 11 <= x < 139:
                expected.extend(struct.pack(">I", seed if seed & 255 else 0))
    assert raw == expected
    first, last = ET.parse(sparse).iter(SVG+"image")
    assert samples(first, 0, 0, 1, 1) == b"\0\x12\x34\x56\x78"
    assert samples(last, 1048575, 1048575, 1, 1) == b"\0\xf1\xe2\xd3\xff"
    print("Verified mixed SVG stacking, opacity, blend, crop, hidden RGB, sparse images and base64")


if __name__ == "__main__":
    check(*sys.argv[1:])
