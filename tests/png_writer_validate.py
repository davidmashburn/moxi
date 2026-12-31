"""Validate the Mojo export without using any Moxi decoding code."""
import struct
import sys
import zlib
from pathlib import Path


def decode(data, width, height, min_chunks=4):
    assert data[:8] == b"\x89PNG\r\n\x1a\n"
    at = 8
    chunks = []
    while at < len(data):
        size, tag = struct.unpack_from(">I4s", data, at)
        at += 8
        payload = data[at:at+size]
        crc, = struct.unpack_from(">I", data, at+size)
        assert crc == zlib.crc32(tag+payload)
        chunks.append((tag, payload))
        at += size+4
    assert at == len(data)
    assert chunks[0] == (b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0))
    assert chunks[1] == (b"sRGB", b"\0")
    assert chunks[-1] == (b"IEND", b"")
    assert len(chunks) >= min_chunks and all(t == b"IDAT" for t, _ in chunks[2:-1])
    unpack = zlib.decompressobj()
    decoded = unpack.decompress(b"".join(p for _, p in chunks[2:-1]))
    assert unpack.eof and not unpack.unused_data
    assert len(decoded) == (1+4*width)*height
    return decoded


def check(data):
    decoded = decode(data, 4101, 12, min_chunks=21)
    expected = bytearray()
    seed = 1
    for y in range(12):
        expected.append(0)
        for _ in range(4101):
            seed = (1664525*seed+1013904223) & 0xFFFFFFFF
            pixel = (0xF9A8207F, seed, 0)[y % 3]
            expected.extend(struct.pack(">I", pixel if pixel & 255 else 0))
    assert decoded == expected
    print("Verified all PNG chunks, checksums and samples with Python zlib")


if __name__ == "__main__":
    check(Path(sys.argv[1]).read_bytes())
