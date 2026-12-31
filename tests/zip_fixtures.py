"""Independent ZIP inputs for the portable forward-only reader."""
from io import BytesIO
from struct import pack, pack_into, unpack_from
import sys
import warnings
from zipfile import ZipFile, ZipInfo, ZIP_STORED, ZIP_DEFLATED

STORED = ZIP_STORED
DEFLATED = ZIP_DEFLATED
LOCAL = b"PK\x03\x04"
DIRECTORY = b"PK\x01\x02"
END = b"PK\x05\x06"


def archive(entries, *, extras=b"", comment=b""):
    output = BytesIO()
    with ZipFile(output, "w") as z:
        for name, content, method in entries:
            item = ZipInfo(name)
            item.extra = extras
            item.comment = comment
            with warnings.catch_warnings():
                warnings.simplefilter("ignore", UserWarning)
                z.writestr(item, content, method)
        z.comment = comment
    return output.getvalue()


def replace(data, offset, fmt, value):
    result = bytearray(data)
    pack_into("<"+fmt, result, offset, value)
    return bytes(result)


def corpus():
    samples = [
        ("mimetype", b"image/openraster", STORED),
        ("data/", b"", STORED),
        ("data/猫.png", bytes(range(256))*404, DEFLATED),
        ("stack.xml", b"<stack/>", DEFLATED),
        ("empty", b"", DEFLATED),
    ]
    yield archive([]), []
    yield archive(samples, extras=pack("<HH", 0xcafe, 3)+b"abc", comment=b"OK"), samples
    many = [(str(i), b"", STORED) for i in range(129)]
    yield archive(many[:128]), many[:128]
    yield archive(many), None
    for length in (512, 513):
        entry = [("a"*length, b"hi", STORED)]
        yield archive(entry), entry if length == 512 else None
    entries = [("a", b"one", STORED), ("b", b"two", DEFLATED)]
    data = archive(entries)
    start = data.index(DIRECTORY)
    second = data.index(DIRECTORY, start+1)
    end = data.index(END)
    # Local order governs streaming. Directory order can differ.
    yield data[:start]+data[second:end]+data[start:second]+data[end:], entries
    yield data[:second]+data[start:second]+data[end:], None
    yield data[:start]+data[end:], None
    yield data+b"!", None
    for i in range(len(data)):
        yield data[:i], None
    for offset in (0, 4, 6, 8, 10, 14, 18, 22, 26, 28, 30, 31,
                   *(start+i for i in (0, 6, 8, 10, 12, 16, 20, 24, 28, 30, 32, 34, 42, 46)),
                   *(end+i for i in (0, 4, 6, 8, 10, 12, 16, 20))):
        yield replace(data, offset, "B", data[offset] ^ 1), None
    for name in ("/x", "a//b", "../x", "x/..", "./x", "x/./y", "x\\y", "x:y", "x/", "x\x01"):
        yield archive([(name, b"hi", STORED)]), None
    yield archive(entries+entries), None
    for tag, n in ((1, 3), (0x7075, 3), (0xcafe, 2), (0xcafe, 4)):
        yield archive(entries, extras=pack("<HH", tag, n)+b"abc"), None

    # Modify both headers. Matching declarations cannot replace validation
    # of the payload, flag combinations, aggregate budget or UTF-8 names.
    tiny = archive([("x", b"hello", DEFLATED)])
    start = tiny.index(DIRECTORY)
    for local, central, fmt, value in (
        (4, 6, "H", 45), (6, 8, "H", 8), (6, 8, "H", 1),
        (8, 10, "H", 12), (14, 16, "I", 0), (18, 20, "I", 0xffffffff),
        (22, 24, "I", 4), (22, 24, "I", 6), (22, 24, "I", 0xffffffff),
        (30, 46, "B", 0x80),
    ):
        yield replace(replace(tiny, local, fmt, value), start+central, fmt, value), None
    over = replace(data, data.index(LOCAL, 1)+22, "I", 64*1024*1024)
    yield replace(over, second+24, "I", 64*1024*1024), None
    for flags in (0x800, 0x806):
        stream = replace(replace(tiny, 6, "H", flags), start+8, "H", flags)
        yield stream, [("x", b"hello", DEFLATED)]
        yield replace(replace(stream, 30, "B", 0xfe), start+46, "B", 0xfe), None
    # One extra byte included in compressed length but after the terminator.
    size = unpack_from("<I", tiny, 18)[0]
    longer = replace(replace(tiny, 18, "I", size+1), start+20, "I", size+1)
    longer = replace(longer, len(longer)-6, "I", start+1)
    yield longer[:start]+b"!"+longer[start:], None


with open(sys.argv[1], "wb") as out:
    for blob, expected in corpus():
        out.write(pack("<IB", len(blob), 255 if expected is None else len(expected)))
        out.write(blob)
        if expected is not None:
            with ZipFile(BytesIO(blob)) as reference:
                for name, content, method in expected:
                    assert reference.read(name) == content
                    path = name.encode()
                    out.write(pack("<IIB", len(path), len(content), method == STORED))
                    out.write(path+content)
