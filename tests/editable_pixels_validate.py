"""Mutate a real mixed Ink drawing independently of the Mojo writer."""
import base64
import hashlib
from pathlib import Path
import struct
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET

from mixed_svg_validate import SVG, samples


def checksum(data):
    value = 14695981039346656037
    for byte in data:
        value = ((value ^ byte) * 1099511628211) & ((1 << 64) - 1)
    return value


def validate(reader, fixture, folder):
    opening = b'<metadata id="moxi-drawing-v1">\n'
    closing = b'</metadata>\n'
    header, tail = fixture.read_bytes().split(opening)
    model, projection = tail.split(closing)
    data = base64.b64decode(model, validate=False)
    assert checksum(data[:-8]) == int.from_bytes(data[-8:], "little")
    assert len(data) == int.from_bytes(data[56:64], "little")
    # A projection change would make existing editable files unreadable.
    assert hashlib.sha256(projection).hexdigest() == (
        "e0f418108f4c26aec24cd507f8dcaddf" "0e8230682d9e76ef12d97edac5ea3e03"
    )
    assert struct.unpack_from("<I", data, 12) == (13,)  # order, blend, pixels
    table = 64 + 4 * 16
    assert data[table:table+2] == bytes([2, 3])
    first = table + 2
    frames = []
    pos = first + 3 * 21
    for _ in range(5):
        frames.append(pos)
        pos += 4 + struct.unpack_from("<I", data, pos)[0]
    assert data[pos:pos+4] == b"MARK"
    a, b, c, off_page, hidden = frames
    assert struct.unpack_from("<HHH", data, off_page+4) == (16383, 16383, 1)
    assert data[off_page+14:hidden] == bytes.fromhex("00 cd 10 ab")

    def changed(name, offset, replacement):
        edited = bytearray(data)
        edited[offset:offset+len(replacement)] = replacement
        struct.pack_into("<Q", edited, len(edited)-8, checksum(edited[:-8]))
        path = folder / (name + ".svg")
        path.write_bytes(header + opening + base64.encodebytes(edited) + closing + projection)
        return path

    def number(name, offset, value):
        return changed(name, offset, struct.pack("<I", value))

    # Confirm rewrapping and recomputing the checksum can produce valid files.
    # The hidden sample does not affect the projection.
    control = changed("hidden-color", hidden+14, b"\x7f")
    subprocess.run([reader, "--load", control], check=True)
    invalid = [
        changed("missing-feature", 12, b"\x05"),
        changed("unsupported-table", table, b"\x06"),
        changed("empty-table", table+1, b"\x00"),
        changed("pixel-base", first, b"\x80"),
        changed("duplicate-layer", first+21, b"\x01"),
        number("zero-width", first+1, 0),
        number("oversize", first+5, 1048577),
        number("tile-budget", first+9, 4097),
        number("overflow-origin", first+13, 2097153),
        number("bad-length", a, 13),
        number("oversize-frame", a, 65535),
        changed("noncanonical-literal", a+13, b"\x00"),
        changed("duplicate-tile", b+4, data[a+4:a+8]),
        changed("unsorted", b, data[c:off_page]+data[b:c]),
        changed("outside-plane", hidden+4, b"\x02"),
        changed("outside-edge", hidden+10, b"\x01"),
        changed("overlapping-runs", b+10+4+64*4, b"\x00\x00"),
        changed("wrong-projection", b+14, b"\x7f"),
        number("mark-in-image", pos+4, 1),
    ]
    subprocess.run([reader, "--reject", *invalid], check=True)
    print(f"Verified canonical mixed SVG projection and {len(invalid)} malformed models")


def validate_masks(reader, fixture, folder):
    image, = ET.parse(fixture).iter(SVG+"image")
    # The first pixel is half covered. The second is completely masked.
    assert samples(image, 5, 7, 65, 1) == (
        bytes.fromhex("00 10 20 30 40") + bytes(63*4) + bytes.fromhex("aa bb cc 80")
    )
    opening = b'<metadata id="moxi-drawing-v1">\n'
    closing = b'</metadata>\n'
    header, tail = fixture.read_bytes().split(opening)
    model, projection = tail.split(closing)
    data = base64.b64decode(model, validate=False)
    assert checksum(data[:-8]) == int.from_bytes(data[-8:], "little")
    table = 64 + 5*16
    assert data[table:table+2] == bytes([3, 4])
    mask = table+2+21
    assert struct.unpack_from("<BBHH", data, mask) == (1, 2, 2, 9)
    assert struct.unpack_from("<BBHH", data, mask+27) == (1, 2, 0, 0)
    assert data[mask+54:mask+60] == bytes(6)
    assert struct.unpack_from("<BBHH", data, mask+81) == (1, 1, 1, 1)
    first = table+2+4*27
    second = first+4+struct.unpack_from("<I", data, first)[0]
    assert struct.unpack_from("<I", data, first+4) == (0,)
    assert struct.unpack_from("<I", data, second+4) == (1,)
    assert data[first+10:first+12] == bytes([0, 128])
    invalid = []
    for name, index, value in (
        ("mask-version", mask, 2),
        ("mask-flags", mask+1, 4),
        ("mask-units", mask+4, 2),
        ("mask-size", first, 2),
        ("mask-order", second+4, 0),
        ("mask-unused", mask+55, 2),
        ("mask-missing", mask+81, 0),
        ("mask-disabled", mask+1, 0),
        ("mask-projection", first+11, 32),
    ):
        changed = bytearray(data)
        changed[index] = value
        struct.pack_into("<Q", changed, len(changed)-8, checksum(changed[:-8]))
        path = folder / (name + ".svg")
        path.write_bytes(header + opening + base64.encodebytes(changed) + closing + projection)
        invalid.append(path)
    subprocess.run([reader, "--reject", *invalid], check=True)
    print(f"Verified masked PNG samples and rejected {len(invalid)} malformed or mismatched models")


def validate_selections(reader, fixture, folder):
    opening = b'<metadata id="moxi-drawing-v1">\n'
    closing = b'</metadata>\n'
    header, tail = fixture.read_bytes().split(opening)
    model, projection = tail.split(closing)
    data = base64.b64decode(model)
    assert checksum(data[:-8]) == int.from_bytes(data[-8:], "little")
    table = 64 + 2*16
    assert data[table:table+2] == bytes([4, 1])
    saved = table + 2 + 27
    assert struct.unpack_from("<IIBBHH", data, saved) == (256, 192, 1, 2, 2, 9)
    assert data[saved+14:saved+42] == bytes(28)
    assert struct.unpack_from("<IIBBHH", data, saved+42) == (256, 192, 1, 3, 0, 0)
    assert struct.unpack_from("<IIBBHH", data, saved+98) == (1048576, 1048576, 1, 3, 1, 1)
    frames = []
    pos = saved + 8*14
    for _ in range(5):
        frames.append(pos)
        pos += 4 + struct.unpack_from("<I", data, pos)[0]
    assert pos == len(data) - 8
    # First the layer mask and source RGBA, then the three selection tiles.
    assert [struct.unpack_from("<I", data, i+4)[0] for i in frames[2:]] == [0, 16386, 268435455]
    invalid = []
    for name, offset, replacement in (
        ("slot-width", saved, bytes(4)),
        ("slot-height", saved+4, struct.pack("<I", 1048577)),
        ("slot-disabled", saved+9, b"\x00"),
        ("slot-empty-width", saved+14, b"\x01"),
        ("slot-empty-tail", saved+41, b"\x01"),
        ("slot-missing", saved+98, bytes(14)),
        ("slot-duplicate", frames[3]+4, bytes(4)),
        ("slot-outside", frames[4]+4, b"\xff"*4),
        ("slot-units", saved+12, b"\x02"),
        ("slot-redundant", saved, bytes(8*14)),
    ):
        changed = bytearray(data)
        changed[offset:offset+len(replacement)] = replacement
        struct.pack_into("<Q", changed, len(changed)-8, checksum(changed[:-8]))
        path = folder / (name + ".svg")
        path.write_bytes(header + opening + base64.encodebytes(changed) + closing + projection)
        invalid.append(path)
    subprocess.run([reader, "--reject", *invalid], check=True)
    print(f"Verified saved selection frames and rejected {len(invalid)} malformed models")


def validate_effects(reader, fixture, folder, tones=False):
    image, = ET.parse(fixture).iter(SVG+"image")
    # The projection trims the transparent edge. Its RGB stays in the editable source.
    expected = "00 a9 75 ed ff" if tones else "00 ed cb a9 ff"
    assert samples(image, 0, 0, 1, 1) == bytes.fromhex(expected)
    opening = b'<metadata id="moxi-drawing-v1">\n'
    closing = b'</metadata>\n'
    header, tail = fixture.read_bytes().split(opening)
    model, projection = tail.split(closing)
    data = base64.b64decode(model, validate=False)
    assert checksum(data[:-8]) == int.from_bytes(data[-8:], "little")
    table = 64 + 2*16
    if tones:
        assert struct.unpack_from("<BBI", data, table) == (6, 1, 61)
        first = table + 6 + 27
        assert data[first:first+2] == bytes([3, 10])
        assert data[first+8:first+14] == bytes([0, 255, 100, 0, 255, 0])
        assert data[first+26:first+41] == bytes(
            [11, 2, 0, 255, 2, 0, 255, 3, 0, 52, 117, 255, 130, 255, 0])
        assert struct.unpack_from("<BB9H", data, first+41) == (
            13, 1, 200, 200, 300, 200, 300, 200, 300, 200, 200)
        malformed = (
            ("short-recipes", table+2, struct.pack("<I", 60)),
            ("long-recipes", table+2, struct.pack("<I", 62)),
            ("oversize-recipes", table+2, bytes([255])*4),
            ("mixer-flag", first+42, bytes([2])),
            ("mixer-gain", first+43, struct.pack("<H", 401)),
            ("mixer-projection", first+41, bytes([128+13])),
            ("tone-black", first+8, bytes([255])),
            ("tone-gamma", first+10, bytes(2)),
            ("tone-points", first+33, bytes([18])),
            ("tone-duplicate", first+35, bytes(1)),
            ("tone-projection", first+36, bytes([116])),
        )
    else:
        assert data[table:table+2] == bytes([5, 1])
        first = table + 2 + 27
        assert data[first] == 2
        assert struct.unpack_from("<BHH", data, first+1) == (3, 1100, 100)
        assert struct.unpack_from("<BHH", data, first+6) == (128+14, 3200, 6400)
        assert data[first+11:first+41] == bytes(30)
        malformed = (
            ("redundant-effects", first, bytes(41)),
            ("too-many-effects", first, b"\x09"),
            ("unknown-effect", first+1, b"\x7f"),
            ("effect-out-of-range", first+2, struct.pack("<H", 1101)),
            ("effect-black", first+4, b"\x65"),
            ("effect-disabled-kelvin", first+7, bytes(2)),
            ("effect-padding", first+40, b"\x01"),
            ("effect-projection", first+1, b"\x83"),
        )
    invalid = []
    for name, offset, replacement in malformed:
        changed = bytearray(data)
        changed[offset:offset+len(replacement)] = replacement
        struct.pack_into("<Q", changed, len(changed)-8, checksum(changed[:-8]))
        path = folder / (name + ".svg")
        path.write_bytes(header + opening + base64.encodebytes(changed) + closing + projection)
        invalid.append(path)
    subprocess.run([reader, "--reject", *invalid], check=True)
    print(f"Verified projected effect colors and rejected {len(invalid)} malformed models")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as temp:
        validate(Path(sys.argv[1]).resolve(), Path(sys.argv[2]), Path(temp))
        if len(sys.argv) > 3:
            validate_masks(Path(sys.argv[1]).resolve(), Path(sys.argv[3]), Path(temp))
        if len(sys.argv) > 4:
            validate_selections(Path(sys.argv[1]).resolve(), Path(sys.argv[4]), Path(temp))
        if len(sys.argv) > 5:
            validate_effects(Path(sys.argv[1]).resolve(), Path(sys.argv[5]), Path(temp))
        if len(sys.argv) > 6:
            validate_effects(Path(sys.argv[1]).resolve(), Path(sys.argv[6]), Path(temp), tones=True)
