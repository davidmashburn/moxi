"""Read the archive independently of Ink's ZIP, XML, PNG and layer code."""
from pathlib import Path
import sys
import xml.etree.ElementTree as ET
import zipfile

from png_writer_validate import decode


def check(path):
    with zipfile.ZipFile(path) as archive:
        assert archive.testzip() is None
        entries = archive.infolist()
        assert len(entries) == 7 and entries[0].filename == "mimetype"
        assert entries[0].header_offset == 0 and not entries[0].extra
        assert entries[0].compress_type == zipfile.ZIP_STORED
        assert archive.read("mimetype") == b"image/openraster"
        root = ET.fromstring(archive.read("stack.xml"))
        assert root.tag == "image" and root.attrib == dict(w="97", h="81", version="0.0.6")
        specs = root.findall("./stack/layer")
        assert [layer.get("name") for layer in specs] == ["風", "Shade & ink", "Paper"]
        assert [layer.get("selected") for layer in specs] == ["false", "true", "false"]
        assert [layer.get("composite-op") for layer in specs] == [
            "svg:screen", "svg:multiply", "svg:src-over"]
        assert specs[0].get("edit-locked") == "true" and specs[0].get("visibility") == "hidden"
        assert specs[1].get("opacity") == "0.60"
        assert (specs[1].get("x"), specs[1].get("y")) == ("-4", "18")
        for layer, (w, h, color) in zip(specs, [
                (21, 9, "140c97ff"), (61, 50, "248ac2ff"), (97, 81, "e6b831ff")]):
            raw = decode(archive.read(layer.get("src")), w, h)
            expected = bytearray((b"\0"+bytes.fromhex(color)*w)*h)
            if layer.get("name") == "Paper":
                expected[1:5] = bytes.fromhex("abcdef00")
            assert raw == expected
        # Opaque base, multiply at 60% over the clipped overlap.
        paper = bytes.fromhex("e6b831ff")
        ink = bytes.fromhex("248ac2ff")
        mixed = bytes(round(b*(2+3*s/255)/5) for b, s in zip(paper, ink))
        merged = bytearray()
        for y in range(81):
            merged.append(0)
            merged.extend(mixed*57+paper*40 if 18 <= y < 68 else paper*97)
        merged[1:5] = bytes(4)
        for name in ["mergedimage.png", "Thumbnails/thumbnail.png"]:
            assert decode(archive.read(name), 97, 81) == merged
    print("Verified ORA member order, checksums, metadata and all five images")


if __name__ == "__main__":
    check(Path(sys.argv[1]))
