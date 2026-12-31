"""Independent ZIP and RGBA fixtures for portable layered image import."""
import io
from pathlib import Path
import struct
import sys
import zipfile
import zlib


def png(w, h, rgba):
    def chunk(key, data):
        return struct.pack(">I", len(data)) + key + data + struct.pack(">I", zlib.crc32(key + data))

    header = struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0)
    rows = (b"\0" + bytes.fromhex(rgba) * w) * h
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header) + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b"")


MIME = ("mimetype", b"image/openraster")
STACK = b"""<image w="97" h="81" version="0.0.6"><stack>
<layer src="data/a.png" name="&#x98A8;" x="66" y="51" opacity="0.75"
       visibility="hidden" composite-op="svg:screen" edit-locked="true"/>
<layer src="data/b.png" name="Shade &amp; ink" x="-4" y="18" opacity="0.6"
       composite-op="svg:multiply" selected="true"/>
<layer src="data/c.png" name="Paper"/>
</stack></image>"""
LAYERS = [("data/c.png", png(97, 81, "e6b831ff")), ("data/a.png", png(21, 9, "140c97ff")),
          ("data/b.png", png(61, 50, "248ac2ff"))]
# Intentionally unrelated viewer previews. An import must use the layer sources.
PREVIEWS = [("mergedimage.png", png(97, 81, "111111ff")), ("Thumbnails/thumbnail.png", png(1, 1, "00000000"))]


def archive(entries, method=zipfile.ZIP_DEFLATED, mime_method=zipfile.ZIP_STORED):
    target = io.BytesIO()
    with zipfile.ZipFile(target, "w") as z:
        for name, content in entries:
            z.writestr(name, content, compress_type=mime_method if name == "mimetype" else method)
    return target.getvalue()


def fixtures():
    manifest = ("stack.xml", STACK)
    items = [MIME, manifest, *LAYERS, *PREVIEWS]
    yield True, archive(items)
    yield True, archive([MIME, ("data/", b""), *reversed(LAYERS), ("Thumbnails/", b""), *PREVIEWS, manifest],
                        zipfile.ZIP_STORED)
    for i in range(len(items)):
        yield False, archive(items[:i] + items[i+1:])
    yield False, archive(items, mime_method=zipfile.ZIP_DEFLATED)
    yield False, archive([manifest, MIME, *items[2:]])
    yield False, archive([("mimetype", b"image/openraster\n"), *items[1:]])
    yield False, archive([("mimetype", b"imagE/openraster"), *items[1:]])
    yield False, archive(items + [("data/spare.png", LAYERS[0][1])])
    yield False, archive(items + [("unknown", b"")])
    yield False, archive([*items[:2], ("data/missing.png", LAYERS[0][1]), *items[3:]])
    yield False, archive([*items[:2], ("data/c.png", LAYERS[0][1][:-1]), *items[3:]])
    yield False, archive([MIME, ("stack.xml", STACK.replace(b"Paper", b"x"*256)), *items[2:]])
    yield False, archive(items)[:-1]
    yield False, archive(items) + b"!"
    # Both transparent planes are sparse, but the decoder must charge both extents.
    zero = png(193, 64, "00000000")
    yield False, archive([*items[:2], ("data/c.png", zero), ("data/a.png", zero), *items[4:]])


if __name__ == "__main__":
    with Path(sys.argv[1]).open("wb") as stream:
        for valid, data in fixtures():
            stream.write(struct.pack("<BI", valid, len(data)))
            stream.write(data)
    if len(sys.argv) > 2:
        Path(sys.argv[2]).write_bytes(next(fixtures())[1])
