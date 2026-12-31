"""Generate independent compressed inputs and expected output for the Mojo reader."""
import random
import struct
import sys
import zlib


def streams():
    rng = random.Random(237)
    # Multiple stored blocks, non-byte-aligned codes, overlapping matches,
    # long Huffman codes, max distance, resets, and mid-stream block changes.
    noise = rng.randbytes(65537)
    samples = (b"", b"a", b"a"*66000, bytes(range(256))*300,
               noise, noise[:32000]*3, bytes(i for i in range(19) for _ in range(1 << i)))
    kinds = set()
    for sample in samples:
        for level, strategy in ((0, 0), (6, 0), (6, zlib.Z_FIXED),
                                (9, zlib.Z_HUFFMAN_ONLY), (1, zlib.Z_RLE)):
            encoder = zlib.compressobj(level, zlib.DEFLATED, 15, 8, strategy)
            stream = encoder.compress(sample)+encoder.flush()
            kinds.add((stream[2] >> 1) & 3)
            yield stream, sample, True
    assert kinds == {0, 1, 2}
    encoder = zlib.compressobj()
    data = bytearray()
    for mode in (zlib.Z_SYNC_FLUSH, zlib.Z_FULL_FLUSH, zlib.Z_FINISH):
        data += encoder.compress(noise)+encoder.compress(samples[3])+encoder.flush(mode)
    yield data, (noise+samples[3])*3, True

    # Valid empty stored blocks exercise the work cap independently of output.
    empty = bytes.fromhex("000000ffff")
    for blocks in (65536, 65537):
        stream = b"\x78\x01"+empty*(blocks-1)+bytes.fromhex("010000ffff00000001")
        assert zlib.decompress(stream) == b""
        yield stream, b"", blocks == 65536

    sample = bytes(range(64))*27
    stream = zlib.compress(sample)
    for end in range(len(stream)):
        yield stream[:end], sample, False
    yield stream, sample[:-1], False
    yield stream, sample+b"!", False
    yield stream+b"!", sample, False
    for index in (0, 1, -1, -2, -3, -4):
        corrupt = bytearray(stream)
        corrupt[index] ^= 1
        yield corrupt, sample, False
    for bad in ("07", "0101000000", "030200", "fdffff", "05000000"):
        yield bytes.fromhex("789c"+bad+"00000001"), b"", False
    # Every single-bit corruption except valid padding codes. Match zlib's
    # result, including the rare changes with a still-valid checksum.
    stream = zlib.compress(samples[-1])
    for _ in range(64):
        changed = bytearray(stream)
        changed[rng.randrange(len(stream))] ^= 1 << rng.randrange(8)
        try:
            decoder = zlib.decompressobj()
            result = decoder.decompress(changed, len(samples[-1])+1)
            if decoder.eof and not decoder.unused_data:
                yield changed, result, True
                continue
        except zlib.error:
            pass
        yield changed, samples[-1], False


def raw_streams():
    # Fixed nine-bit literals move the final seven-bit end code through
    # every possible byte alignment, including no padding at all.
    samples = [bytes(range(240, 240+i)) for i in range(9)]
    samples += [bytes(range(256))*330, random.Random(13).randbytes(65538)]
    kinds = set()
    for sample in samples:
        for level, strategy in ((0, 0), (6, 0), (9, zlib.Z_FIXED)):
            encoder = zlib.compressobj(level, zlib.DEFLATED, -15, 8, strategy)
            stream = encoder.compress(sample)+encoder.flush()
            kinds.add((stream[0] >> 1) & 3)
            yield stream, sample, True
            yield stream[:-1], sample, False
            yield stream+b"!", sample, False
            yield stream, sample+b"!", False
            if sample:
                yield stream, sample[:-1], False
    assert kinds == {0, 1, 2}
    encoder = zlib.compressobj(wbits=-15)
    stream = (encoder.compress(samples[-2])+encoder.flush(zlib.Z_SYNC_FLUSH)
              +encoder.compress(samples[-1])+encoder.flush())
    yield stream, samples[-2]+samples[-1], True
    for bad in ("07", "0101000000", "030200", "fdffff", "05000000"):
        yield bytes.fromhex(bad), b"", False


with open(sys.argv[1], "wb") as output:
    for raw, corpus in ((False, streams()), (True, raw_streams())):
        for encoded, decoded, valid in corpus:
            output.write(struct.pack("<IIBB", len(encoded), len(decoded), valid, raw))
            output.write(encoded)
            if valid:
                output.write(decoded)
