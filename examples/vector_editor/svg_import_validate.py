"""Local synthetic SVG -> real Foundation/Mojo -> Inkscape raster comparison.

The binary must link tests/vector_svg_import.m and MoxiSVGImport.m. Temporary
fixtures are automatically removed. Requires installed Inkscape and Pillow.
"""
from __future__ import annotations
import argparse
from pathlib import Path
import re
import subprocess
import tempfile
import xml.etree.ElementTree as ET
from PIL import Image, ImageChops

INKSCAPE = "/Applications/Inkscape.app/Contents/MacOS/inkscape"
SVG = "http://www.w3.org/2000/svg"


def run(*args):
    result = subprocess.run(args, capture_output=True, text=True)
    if result.returncode:
        raise AssertionError((args, result.returncode, result.stdout[-1000:], result.stderr[-1000:]))


def image(path):
    png = path.with_suffix(".png")
    run(INKSCAPE, str(path), "--export-type=png", "--export-width=1024", "--export-height=1024", f"--export-filename={png}")
    assert png.is_file(), path
    return Image.open(png).convert("RGBA")


def difference(reference, actual):
    raw_max = max(hi for lo, hi in ImageChops.difference(reference, actual).getextrema())
    changed = maximum = 0
    # Unpremultiplied RGB at nearly-transparent edge pixels magnifies rounding.
    # Compare both visible composites, without materializing million-tuple lists.
    for background in (0, 255):
        backdrop = Image.new("RGBA", reference.size, (background,)*3+(255,))
        lhs = Image.alpha_composite(backdrop, reference).convert("RGB")
        rhs = Image.alpha_composite(backdrop, actual).convert("RGB")
        channels = ImageChops.difference(lhs, rhs).split()
        magnitude = ImageChops.lighter(ImageChops.lighter(channels[0], channels[1]), channels[2])
        changed = max(changed, reference.width*reference.height-magnitude.histogram()[0])
        maximum = max(maximum, magnitude.getextrema()[1])
    return changed, maximum, raw_max


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("binary", type=Path)
    parser.add_argument("--fixture", type=Path, help="iPad moth or marigold export")
    parser.add_argument("--fixture-only", action="store_true", help="Run only the explicitly supplied iPad fixture")
    parser.add_argument("--fixture-paths", type=int, choices=(9, 19, 43), help="Require this exact iPad fixture path count")
    args = parser.parse_args()
    binary = str(args.binary.resolve())
    fixtures = [
        "<g transform='translate(5 3)' fill='navy'><path d='M20 20L220 20 220 220 20 220z'/></g>",
        "<g fill='none' stroke='red' stroke-width='7' stroke-linecap='round' stroke-linejoin='round'><path d='m20 200c0-180 200-180 200 0s-200 80-200 0'/></g>",
        "<g transform='rotate(90 128 128)' fill='#f03495'><path d='M20 200Q20 20 128 128T236 200L128 220z'/></g>",
        "<g transform='translate(20,10) scale(.8)' style='fill:none;stroke:#123;stroke-width:8;stroke-linecap:round;stroke-linejoin:round'><path d='M0 0h200v200h-200z'/></g>",
        "<g transform='matrix(1,.1,.2,.8,0,0)' fill='#f03' fill-opacity='0.5333333333333333'><path d='M20 20C200 20 20 200 220 220L20 220 220 20z'/></g>",
        "<g xmlns:inkscape='http://www.inkscape.org/namespaces/inkscape' inkscape:groupmode='layer' inkscape:label='Synthetic'><path fill='orange' d='M30 30L220 220 30 220 220 30z'/></g>",
        "<g fill='red'><path d='M20 20L210 20 210 210 20 210z'/><g fill='#0066cc' fill-opacity='0.5019607843137255'><path d='M128 10C250 10 250 220 128 220C20 220 20 10 128 10z'/></g><path fill='lime' d='M100 100L160 100 128 180z'/></g>",
        "<g fill='purple'><path d='M5 5C50 5 50 60 5 60z'/></g>",
        "<path fill='teal' d='M30 220C220 20 30 20 30 220z'/>",
    ]
    names = "black silver gray grey white maroon red purple fuchsia green lime olive yellow navy blue teal aqua orange rebeccapurple".split()
    fixtures.append("".join(f"<path fill='{name}' d='M{i*13} 20h13v200h-13z'/>" for i,name in enumerate(names)))
    fixtures.append("<path fill='rgb(230,157,35)' d='M20 20L220 20 220 220 20 220z'/><path fill='none' stroke='rgb(32,35,50)' stroke-width='3' stroke-linecap='round' stroke-linejoin='round' d='M40 128C60 20 200 220 220 128'/>")
    fixtures.append("<g transform='translate(30 5) rotate(17) scale(.75) skewX(12)' fill='navy'><path d='M20 20C220 20 20 220 220 220L20 220z'/></g>")
    fixtures.append("<g transform='translate(230 10) scale(-.8 .8)' fill='none' stroke='teal' stroke-width='9' stroke-linecap='round' stroke-linejoin='round'><path d='M20 20C220 20 20 220 220 220L20 220z'/></g>")
    path_fixture_count = len(fixtures)
    primitives = [
        ("plan-rounded-and-curve", "<g id='pair' transform='translate(10 5)'><rect id='tile' x='0' y='0' width='60' height='40' rx='8' fill='#267dcc'/><path id='curve' d='M70 40C70 0 130 0 130 40Z' fill='#dd5522'/></g>"),
        ("rect", "<g transform='translate(6 9)' fill='#f03'><rect x='20' y='20' width='190' height='200'/></g>"),
        ("rounded-elliptical", "<g transform='translate(8 4) skewX(5)' fill='teal'><rect x='15' y='20' width='190' height='200' rx='45' ry='20'/></g>"),
        ("circle", "<circle cx='128' cy='128' r='90' fill='#123456'/>"),
        ("ellipse", "<ellipse cx='128' cy='128' rx='100' ry='42' fill='#123456'/>"),
        ("affine-ellipse-alpha", "<g transform='translate(20 8) matrix(.9,.1,.1,.8,0,0)' fill='orange' fill-opacity='0.5333333333333333'><ellipse cx='118' cy='128' rx='90' ry='55'/></g>"),
        ("round-lines", "<g transform='translate(10 5) scale(.9)' fill='none' stroke='rgb(32,35,50)' stroke-width='7' stroke-linecap='round' stroke-linejoin='round'><line x1='20' y1='20' x2='225' y2='225'/><polyline points='20,225 20,128 128,128 128,20'/></g>"),
        ("concave-polygon", "<g transform='translate(10 5)' fill='#f90'><polygon points='10 10,210 10,210 210,110 110,10 210'/></g>"),
        ("rounded-clamped", "<rect x='20' y='20' width='180' height='180' ry='999' fill='purple'/>"),
        ("stroked-conics", "<g fill='none' stroke='teal' stroke-width='7' stroke-linecap='round' stroke-linejoin='round'><circle cx='70' cy='128' r='48'/><ellipse cx='188' cy='128' rx='38' ry='85'/></g>"),
    ]
    fixtures.extend(body for name, body in primitives)
    # Fixture-specific regression ceilings from Inkscape 1.4.4. These are not
    # universal raster guarantees; exact primitives retain exact comparisons.
    primitive_limits = {
        "plan-rounded-and-curve": (512,32), "rect": (0,0),
        "rounded-elliptical": (1024,64), "circle": (2600,48),
        "ellipse": (0,0), "affine-ellipse-alpha": (1800,24),
        "round-lines": (0,0), "concave-polygon": (0,0),
        "rounded-clamped": (3300,128), "stroked-conics": (6200,48),
    }
    with tempfile.TemporaryDirectory(prefix="moxi-svg-import-") as directory:
        root = Path(directory)
        count = worst = total_changed = peak = 0
        for index, body in enumerate(fixtures):
            if args.fixture_only:
                assert args.fixture, "--fixture-only requires --fixture"
                break
            source = root / f"{index}-source.svg"
            dimensions = "width='256' height='256' viewBox='0 0 256 256'"
            if index == 7:
                dimensions = "width='25.4mm' height='1in' viewBox='0 0 64 64'"
            elif index == path_fixture_count:
                dimensions = "width='160' height='100' viewBox='0 0 160 100'"
            source.write_text(f"<svg xmlns='{SVG}' {dimensions}>{body}</svg>")
            reference = image(source)
            # Ordinary source, actual Inkscape save, and a second save are imported.
            saved = root / f"{index}-inkscape.svg"
            run(INKSCAPE, str(source), "--export-type=svg", f"--export-filename={saved}")
            assert saved.is_file()
            resaved = root / f"{index}-inkscape-resaved.svg"
            run(INKSCAPE, str(saved), "--export-type=svg", f"--export-filename={resaved}")
            for variant in (source, saved, resaved):
                output = variant.with_name(variant.stem + "-imported.svg")
                run(binary, "--convert", str(variant), str(output))
                actual = image(output)
                changed, maximum, raw_max = difference(reference, actual)
                worst = max(worst, maximum)
                total_changed += changed
                name = str(index) if index < path_fixture_count else primitives[index-path_fixture_count][0]
                print(f"raster fixture={name} variant={variant.stem} changed={changed}/1048576 max={maximum} raw_rgba_max={raw_max}", flush=True)
                if index < path_fixture_count:
                    assert changed < 1500 and maximum <= 1, (index, variant, changed, maximum)
                else:
                    # Conics have a separate 0.001-world-unit geometry gate.
                    changed_limit, maximum_limit = primitive_limits[name]
                    assert changed <= changed_limit and maximum <= maximum_limit, (index, variant, changed, maximum)
                # All imported paths remain author M/L/C/Z rather than sampled lines.
                paths = ET.parse(output).findall(f".//{{{SVG}}}path")
                if any(c in body for c in ("C", "c", "Q", "q")) and index in (1, 2, 4):
                    assert any("C" in p.attrib["d"] for p in paths)
                if variant == source:
                    # Once represented as editable cubics, an actual Inkscape
                    # save and another ordinary import must not accumulate loss.
                    edited_saved = output.with_name(output.stem + "-saved.svg")
                    reopened = output.with_name(output.stem + "-reopened.svg")
                    run(INKSCAPE, str(output), "--export-type=svg", f"--export-filename={edited_saved}")
                    run(binary, "--convert", str(edited_saved), str(reopened))
                    second_changed, second_maximum, _ = difference(actual, image(reopened))
                    print(f"editable-save fixture={name} changed={second_changed} max={second_maximum}", flush=True)
                    assert second_changed < 1500 and second_maximum <= 1
                    count += 1
                count += 1
                peak = max(peak, sum(p.stat().st_size for p in root.iterdir()))
        if args.fixture:
            # Read only: original local author file is never modified by Inkscape.
            source = root / "drawing-source.svg"
            source.write_bytes(args.fixture.read_bytes())
            reference = image(source)
            saved = root / "drawing-inkscape.svg"
            run(INKSCAPE, str(source), "--export-type=svg", f"--export-filename={saved}")
            resaved = root / "drawing-inkscape-resaved.svg"
            run(INKSCAPE, str(saved), "--export-type=svg", f"--export-filename={resaved}")
            original = ET.parse(source).findall(f".//{{{SVG}}}path")
            assert len(original) in (9, 19, 43)
            if args.fixture_paths is not None:
                assert len(original) == args.fixture_paths
            for variant in (source, saved, resaved):
                output = variant.with_name(variant.stem + "-imported.svg")
                run(binary, "--convert", str(variant), str(output))
                paths = ET.parse(output).findall(f".//{{{SVG}}}path")
                assert len(paths) == len(original) and all("C" in p.attrib["d"] for p in paths[:9])
                actual = image(output)
                changed, maximum, raw_max = difference(reference, actual)
                print(f"{args.fixture.stem} variant={variant.stem} paths={len(original)} changed={changed}/1048576 max={maximum} raw_rgba_max={raw_max}", flush=True)
                if len(original) == 43:
                    assert (changed, maximum, raw_max) == (0, 0, 0)
                elif len(original) == 19:
                    assert changed <= 64 and maximum <= 16
                    # Only native A dots are reparameterized. Keep the old exact
                    # raster contract for the rest of the 19-path author fixture.
                    outside_reference, outside_actual = reference.copy(), actual.copy()
                    for x in (167, 661):
                        box = (int(x*reference.width/834)-3, int(312*reference.height/1042)-3,
                               int((x+6)*reference.width/834)+4, int(318*reference.height/1042)+4)
                        outside_reference.paste((0,0,0,0), box)
                        outside_actual.paste((0,0,0,0), box)
                    assert difference(outside_reference, outside_actual) == (0,0,0)
                else:
                    assert changed < 100 and maximum <= 1
                if variant == source:
                    # Original has absolute cubics, no transforms. Author values
                    # and paint order must survive exactly as Float64 values.
                    for before, after in zip(original, paths):
                        numbers = r"[-+]?(?:\d*\.\d+|\d+\.?\d*)(?:[eE][-+]?\d+)?"
                        if not re.search(r"[Aa]", before.attrib["d"]):
                            assert list(map(float,re.findall(numbers,before.attrib["d"]))) == list(map(float,re.findall(numbers,after.attrib["d"])))
                        if before.attrib.get("stroke"):
                            assert float(before.attrib["stroke-width"]) == float(after.attrib["stroke-width"])
                        for paint in ("fill", "stroke"):
                            if before.attrib.get(paint, "none") != "none":
                                rgb = tuple(map(int,re.findall(r"\d+",before.attrib[paint])))
                                assert rgb == tuple(map(int,re.findall(r"\d+",after.attrib[paint])))
                count += 1
                worst = max(worst, maximum)
                total_changed += changed
                peak = max(peak, sum(p.stat().st_size for p in root.iterdir()))
        # XML may parse, but unsupported author geometry must reject the full stage.
        for body in ("<path d='M0 0L1 1M2 2L3 3'/>", "<path d='M0 0A1 1 0 0 1 2 2'/>",
                     "<path d='M0 0L1 1L2 2'/>", "<metadata id='other'>TU9YSV...stale</metadata><path d='M0 0L1 0L0 1z'/>",
                     "<circle r='1e12'/>", "<polyline points='0 0 1 1 2 2'/>",
                     "<rect width='10' height='10'/><path d='M0 0A3 3 45 0 1 3 3'/>",
                     "<g transform='scale(2 3)' fill='none' stroke='red' stroke-linecap='round' stroke-linejoin='round'><circle r='1'/></g>"):
            bad = root / "rejected.svg"
            bad.write_text(f"<svg xmlns='{SVG}' width='256' height='256'>{body}</svg>")
            result = subprocess.run([binary, "--convert", str(bad), str(root / "discard.svg")], capture_output=True)
            assert result.returncode != 0, body
        print(f"SVG import PASS: {count} source/real-Inkscape comparisons, max_channel={worst}, changed_total={total_changed}, scratch_peak={peak} bytes")


if __name__ == "__main__":
    main()
