"""Mutate a real mixed Ink drawing independently of the Mojo writer."""
import base64
import hashlib
from pathlib import Path
import struct
import subprocess
import sys
import tempfile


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
        changed("unsupported-table", table, b"\x03"),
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


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as temp:
        validate(Path(sys.argv[1]).resolve(), Path(sys.argv[2]), Path(temp))
