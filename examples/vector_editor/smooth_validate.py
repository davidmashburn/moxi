#!/usr/bin/env python3
"""Independent geometry sampling + same-scale local Inkscape oracle.

Run smooth_check --export first, then this script from the same scratch directory.
Only synthetic fixture JSON produced in this directory is read. All generated
SVG/PNG files live in a temporary child directory which is removed on exit.
"""
import json
import math
import pathlib
import shutil
import subprocess
import tempfile

from PIL import Image, ImageChops, ImageFilter

ROOT = pathlib.Path.cwd()
INKSCAPE = shutil.which("inkscape") or "/Applications/Inkscape.app/Contents/MacOS/inkscape"
FLAT_ERROR = .002
CELL = .5


def midpoint(a, b):
    return ((a[0] + b[0]) / 2, (a[1] + b[1]) / 2)


def distance_squared(p, a, b):
    x, y = b[0] - a[0], b[1] - a[1]
    length = x * x + y * y
    t = min(1, max(0, ((p[0] - a[0]) * x + (p[1] - a[1]) * y) / length)) if length else 0
    return (p[0] - a[0] - t * x) ** 2 + (p[1] - a[1] - t * y) ** 2


def flatten(control, out, depth=0):
    a, b, c, d = control
    if max(distance_squared(b, a, d), distance_squared(c, a, d)) <= FLAT_ERROR ** 2:
        out.append(d)
        return
    assert depth < 24, "independent flatten cap"
    ab, bc, cd = midpoint(a, b), midpoint(b, c), midpoint(c, d)
    abc, bcd = midpoint(ab, bc), midpoint(bc, cd)
    center = midpoint(abc, bcd)
    flatten((a, ab, abc, center), out, depth + 1)
    flatten((center, bcd, cd, d), out, depth + 1)


def spatial(points):
    grid = {}
    edges = list(zip(points, points[1:]))
    for index, (a, b) in enumerate(edges):
        for x in range(math.floor(min(a[0], b[0]) / CELL), math.floor(max(a[0], b[0]) / CELL) + 1):
            for y in range(math.floor(min(a[1], b[1]) / CELL), math.floor(max(a[1], b[1]) / CELL) + 1):
                grid.setdefault((x, y), []).append(index)
    return grid, edges


def sampled_directed(points, target, bound):
    grid, edges = spatial(target)
    radius = math.ceil((bound + FLAT_ERROR) / CELL) + 1
    maximum = 0.0
    # Include every source vertex and midpoint, including duplicate contacts.
    samples = points + [midpoint(a, b) for a, b in zip(points, points[1:])]
    for p in samples:
        x, y = math.floor(p[0] / CELL), math.floor(p[1] / CELL)
        found = set()
        for xx in range(x - radius, x + radius + 1):
            for yy in range(y - radius, y + radius + 1):
                found.update(grid.get((xx, yy), ()))
        assert found, "no nearby certified geometry"
        nearest = min(distance_squared(p, *edges[i]) for i in found)
        maximum = max(maximum, math.sqrt(nearest))
    assert maximum <= bound + FLAT_ERROR + 1e-8, (maximum, bound)
    return maximum


def validate(path):
    data = json.loads(path.read_text())
    source, knots, bound = data["source"], data["knots"], data["bound"]
    join_angles = []
    for a, b, c in zip(knots, knots[1:], knots[2:]):
        incoming = (b[0]-b[2], b[1]-b[3]) if a[6] else (b[0]-a[0], b[1]-a[1])
        outgoing = (b[4]-b[0], b[5]-b[1]) if b[6] else (c[0]-b[0], c[1]-b[1])
        length = math.hypot(*incoming)*math.hypot(*outgoing)
        if length:
            cosine = sum(x*y for x, y in zip(incoming, outgoing))/length
            join_angles.append(math.degrees(math.acos(min(1, max(-1, cosine)))))
    number = lambda v: format(v, ".17g")
    pair = lambda p: f"{number(p[0])},{number(p[1])}"
    raw = "M" + " L".join(pair(p) for p in source)
    candidate = "M" + pair(knots[0])
    flat = [tuple(knots[0][:2])]
    for a, b in zip(knots, knots[1:]):
        if a[6] == 0:
            candidate += " L" + pair(b)
            flat.append(tuple(b[:2]))
        else:
            controls = (tuple(a[:2]), tuple(a[4:6]), tuple(b[2:4]), tuple(b[:2]))
            candidate += " C" + pair(a[4:6]) + " " + pair(b[2:4]) + " " + pair(b)
            flatten(controls, flat)
    source_xy = [tuple(p[:2]) for p in source]
    forward = sampled_directed(source_xy, flat, bound)
    reverse = sampled_directed(flat, source_xy, bound)
    with tempfile.TemporaryDirectory(prefix="raster-", dir=ROOT) as temporary:
        temporary = pathlib.Path(temporary)
        images = []
        for name, d in (("raw", raw), ("candidate", candidate)):
            svg = (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 256 256">'
                   f'<path d="{d}" fill="none" stroke="#1758b2" stroke-width="3" '
                   'stroke-opacity="0.37" stroke-linecap="round" stroke-linejoin="round"/></svg>')
            input_path, output_path = temporary / (name + ".svg"), temporary / (name + ".png")
            input_path.write_text(svg)
            subprocess.run([INKSCAPE, str(input_path), "--export-type=png", "--export-width=1024",
                            "--export-height=1024", "--export-filename=" + str(output_path)],
                           check=True, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
            images.append(Image.open(output_path).convert("RGBA"))
        masks = [im.getchannel("A").point(lambda a: 255 if a > 8 else 0) for im in images]
        required_radius = None
        # 0.5 world px * 4 raster pixels/world px + two antialias pixels.
        for radius in range(5):
            kernel = 2 * radius + 1
            outside = [ImageChops.subtract(masks[i], masks[1-i].filter(ImageFilter.MaxFilter(kernel)))
                       for i in range(2)]
            if all(image.getbbox() is None for image in outside):
                required_radius = radius
                break
        assert required_radius is not None, "raster exceeds certified tolerance plus antialias allowance"
        backgrounds = []
        for im in images:
            background = Image.new("RGBA", im.size, "white")
            background.alpha_composite(im)
            backgrounds.append(background.convert("RGB"))
        diff = ImageChops.difference(*backgrounds)
        changed = sum(any(pixel) for pixel in diff.get_flattened_data())
        peak = sum(item.stat().st_size for item in temporary.iterdir())
    print(f"ORACLE {path.stem} source_to_fit={forward:.9f} fit_to_source={reverse:.9f} "
          f"certificate={bound:.9f} raster_dilate_px={required_radius} "
          f"changed={changed}/1048576 max_join_deg={max(join_angles, default=0):.5f} scratch_B={peak}", flush=True)


def main():
    paths = sorted(ROOT.glob("fixture-*.json"))
    assert len(paths) == 5, "run smooth_check --export first"
    for path in paths:
        validate(path)
    print("SMOOTH_ORACLE PASS")


if __name__ == "__main__":
    main()
