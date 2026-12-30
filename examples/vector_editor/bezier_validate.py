#!/usr/bin/env python3
"""Independent binary/SVG/Inkscape check, using synthetic fixtures only.

Run after building bezier_check: python3 examples/vector_editor/bezier_validate.py /tmp/moxi-bezier-check
All artifacts live in an automatically removed temporary directory.
"""
from __future__ import annotations

import argparse
import csv
import ctypes
import pathlib
import re
import shutil
import struct
import subprocess
import tempfile
import xml.etree.ElementTree as ET

from PIL import Image, ImageChops


def decode(data: bytes):
    magic, version, flags, count, length, reserved, checksum = struct.unpack_from("<8sHHIIIQ", data)
    assert magic == b"MOXBEZ01" and version == 1 and flags <= 1 and reserved == 0
    assert length == len(data) and count <= 65536
    h = 14695981039346656037
    for b in data[:24] + data[32:]:
        h = ((h ^ b) * 1099511628211) & ((1 << 64) - 1)
    assert checksum == h
    offset = 32
    knots = []
    for _ in range(count):
        tag = data[offset]
        assert tag < 8
        x, y = struct.unpack_from("<dd", data, offset + 1)
        offset += 17
        incoming = outgoing = (x, y)
        if tag & 2:
            incoming = struct.unpack_from("<dd", data, offset)
            offset += 16
        if tag & 4:
            outgoing = struct.unpack_from("<dd", data, offset)
            offset += 16
        knots.append(((x, y), incoming, outgoing, tag & 1))
    assert offset == length
    return knots, bool(flags)


def path_data(knots, closed):
    if not knots:
        return ""
    xy = lambda pair: " ".join(repr(x) for x in pair)
    d = "M" + xy(knots[0][0])
    segments = len(knots) if closed else len(knots) - 1
    if segments == 0 or (len(knots) == 1 and knots[0][3] == 0):
        d += "L" + xy(knots[0][0])
    for i in range(segments):
        a, b = knots[i], knots[(i + 1) % len(knots)]
        if a[3]:
            d += "C" + xy(a[2]) + " " + xy(b[1]) + " " + xy(b[0])
        elif not (closed and i == segments - 1):
            d += "L" + xy(b[0])
    return d + ("Z" if closed else "")


def render(inkscape: str, path: pathlib.Path):
    output = path.with_suffix(".png")
    result = subprocess.run(
        [inkscape, str(path), "--export-type=png", "--export-width=1024", "--export-height=1024",
         "--export-filename=" + str(output)],
        stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
    )
    assert result.returncode == 0 and output.exists(), result.stderr[-1500:]
    with Image.open(output) as im:
        return im.convert("RGBA")


def white(image):
    result = Image.new("RGBA", image.size, "white")
    result.alpha_composite(image)
    return result.convert("RGB")


class CGPoint(ctypes.Structure):
    _fields_ = [("x", ctypes.c_double), ("y", ctypes.c_double)]


class NativeOracle:
    """Independent macOS cubic winding and exact-style stroke reference."""
    def __init__(self):
        cg = ctypes.CDLL("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics")
        ptr, double = ctypes.c_void_p, ctypes.c_double
        cg.CGPathCreateMutable.restype = ptr
        cg.CGPathMoveToPoint.argtypes = [ptr, ptr, double, double]
        cg.CGPathAddLineToPoint.argtypes = [ptr, ptr, double, double]
        cg.CGPathAddCurveToPoint.argtypes = [ptr, ptr] + [double] * 6
        cg.CGPathCloseSubpath.argtypes = [ptr]
        cg.CGPathContainsPoint.argtypes = [ptr, ptr, CGPoint, ctypes.c_bool]
        cg.CGPathContainsPoint.restype = ctypes.c_bool
        cg.CGPathCreateCopyByStrokingPath.argtypes = [ptr, ptr, double, ctypes.c_int, ctypes.c_int, double]
        cg.CGPathCreateCopyByStrokingPath.restype = ptr
        cg.CGPathRelease.argtypes = [ptr]
        self.cg = cg

    def check(self, knots, closed, queries):
        cg = self.cg
        # CoreGraphics stroke-outline construction approximates curves. Build
        # at 1024x scale so its absolute construction tolerance is <0.001 of a
        # source unit; default-scale outlines can differ by >0.03 near a cusp.
        scale = 1024.0
        xy = lambda point: (point[0] * scale, point[1] * scale)
        path = cg.CGPathCreateMutable()
        cg.CGPathMoveToPoint(path, None, *xy(knots[0][0]))
        segments = len(knots) if closed else len(knots) - 1
        if segments == 0 or (len(knots) == 1 and knots[0][3] == 0):
            cg.CGPathAddLineToPoint(path, None, *xy(knots[0][0]))
        for i in range(segments):
            a, b = knots[i], knots[(i + 1) % len(knots)]
            if a[3]:
                cg.CGPathAddCurveToPoint(path, None, *xy(a[2]), *xy(b[1]), *xy(b[0]))
            elif not (closed and i == segments - 1):
                cg.CGPathAddLineToPoint(path, None, *xy(b[0]))
        if closed:
            cg.CGPathCloseSubpath(path)
        stroke = cg.CGPathCreateCopyByStrokingPath(path, None, 7.0 * scale, 1, 1, 10.0)
        assert path and stroke
        checked = unresolved = 0
        try:
            for filled, x, y, actual in csv.reader(queries.read_text().splitlines()):
                filled, actual = int(filled), int(actual)
                if actual == 3:
                    unresolved += 1
                    continue
                assert actual in (1, 2)
                expected = cg.CGPathContainsPoint(path if filled else stroke, None, CGPoint(float(x)*scale, float(y)*scale), False)
                assert (actual == 2) == expected, (filled, x, y, actual, expected)
                checked += 1
        finally:
            cg.CGPathRelease(stroke)
            cg.CGPathRelease(path)
        return checked, unresolved


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", type=pathlib.Path)
    args = parser.parse_args()
    inkscape = shutil.which("inkscape") or "/Applications/Inkscape.app/Contents/MacOS/inkscape"
    assert pathlib.Path(inkscape).is_file(), "Installed Inkscape CLI required"
    max_scratch = 0
    worst_flat = 0
    native = NativeOracle()
    native_checked = native_unresolved = 0
    with tempfile.TemporaryDirectory(prefix="moxi-bezier-raster-") as directory:
        root = pathlib.Path(directory)
        subprocess.run([str(args.binary.resolve()), "--artifacts", str(root)], check=True)
        for kind in range(11):
            knots, closed = decode((root / f"{kind}.bez").read_bytes())
            checked, unresolved = native.check(knots, closed, root / f"{kind}.hits")
            native_checked += checked
            native_unresolved += unresolved
            for filled in range(2):
                prefix = f"{kind}-{filled}"
                exact = root / f"{prefix}-exact.svg"
                tree = ET.parse(exact)
                path = tree.find(".//{http://www.w3.org/2000/svg}path")
                assert path is not None
                assert path.attrib["opacity"] == "0.5019607843137255"
                expected = path_data(knots, closed)
                if filled and len(knots) == 1 and knots[0][3] == 0:
                    expected = "M" + " ".join(repr(x) for x in knots[0][0]) + ("Z" if closed else "")
                if not filled and len(knots) == 1 and knots[0][3] == 0:
                    expected = expected.removesuffix("Z")
                # Independent wire parser -> same exact Float64 control values
                # and SVG commands. Decimal spellings may differ canonically.
                tokenize = lambda d: [float(v) if v not in "MLCZ" else v
                                      for v in re.findall(r"[MLCZ]|[-+]?\d*\.?\d+(?:[eE][-+]?\d+)?", d)]
                assert tokenize(path.attrib["d"]) == tokenize(expected)
                style = ('fill="#f03495" fill-rule="nonzero"' if filled else
                         'fill="none" stroke="#f03495" stroke-width="7" stroke-linecap="round" stroke-linejoin="round"')
                reference = root / f"{prefix}-reference.svg"
                reference.write_text('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 256 256">'
                                     '<g transform="translate(3.125 -2.5)"><path ' + style +
                                     ' opacity="0.5019607843137255" d="' + expected + '"/></g></svg>')
                actual = render(inkscape, exact)
                oracle = render(inkscape, reference)
                assert actual.tobytes() == oracle.tobytes(), (kind, filled, "exact SVG raster mismatch")
                flat = render(inkscape, root / f"{prefix}-flat.svg")
                diff = ImageChops.difference(white(oracle), white(flat))
                values = list(diff.get_flattened_data())
                changed = sum(max(p) != 0 for p in values)
                maximum = max(max(p) for p in values)
                total = sum(sum(p) for p in values)
                worst_flat = max(worst_flat, maximum)
                print(f"RASTER kind={kind} filled={filled} exact_changed=0 flat_changed={changed}/1048576 flat_max={maximum} flat_abs_sum={total}", flush=True)
                assert changed < 20000 and maximum <= 64, (kind, filled, changed, maximum)
                max_scratch = max(max_scratch, sum(p.stat().st_size for p in root.iterdir()))
        print(f"Independent frames and 22 exact SVG/Inkscape comparisons PASS; flat_max={worst_flat}; scratch_peak={max_scratch} bytes")
        print(f"CoreGraphics cubic winding/round-stroke queries PASS: checked={native_checked}, unresolved={native_unresolved}")


if __name__ == "__main__":
    main()
