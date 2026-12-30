"""Compare SVG before and after import using independent Inkscape renders.

Accepts ordinary_check or the legacy svg_import_check conversion binary.
Temporary fixtures are removed automatically. Requires Inkscape and Pillow.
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
        ("rotated-arc", "<path fill='#158866' d='M70 80 A95 55 28 0 1 205 160 L128 220 Z'/>"),
        ("large-arc", "<path fill='#028899' d='M128 90 a55 36 -17 1 0 55 36 Z'/>"),
        ("corrected-arc", "<path fill='red' d='M30 130 A20 15 13 0 1 226 130 Z'/>"),
        ("box-linear", "<defs><linearGradient id='wash'><stop offset='0' stop-color='#103050'/><stop offset='1' stop-color='#f0e040'/></linearGradient></defs><path d='M30 30C230 30 230 210 30 210Z' fill='url(#wash)'/><rect x='10' y='10' width='150' height='60' transform='matrix(0 1 -1 0 250 10)' fill='url(#wash)'/>"),
        ("box-radial", "<defs><radialGradient id='wash' cx='40%' cy='60%' r='50%'><stop offset='0' stop-color='red'/><stop offset='1' stop-color='blue'/></radialGradient></defs><rect x='30' y='55' width='180' height='105' fill='url(#wash)'/>"),
        # Inkscape 1.4.4 ignores transforms on clipPath itself. Exercise
        # those against browser SVG engines in vector_workflows instead.
        ("clip-transform", "<defs><clipPath id='win' clipPathUnits='userSpaceOnUse'><rect transform='translate(12 10) scale(2)' x='3' y='4' width='60' height='50'/></clipPath></defs><g transform='translate(10 18)' opacity='.5' clip-path='url(#win)'><rect width='180' height='170' fill='red'/><rect x='70' width='140' height='170' fill='blue'/></g><rect transform='translate(80 110)' width='175' height='135' style='clip-path:url(#win);fill:orange'/>"),
        ("clip-hole", "<defs><clipPath id='win'><path clip-rule='evenodd' d='M20 20H210V210H20Z M60 60H120V160H60Z'/></clipPath></defs><rect width='256' height='256' clip-path='url(#win)' fill='purple'/>"),
        ("group-opacity", "<g opacity='.5'><rect width='170' height='140' fill='red'/><g fill='blue'><rect x='60' y='40' width='160' height='140'/></g></g><rect x='5' y='10' width='30' height='40' fill='orange'/>"),
        ("transparent-end", "<defs><linearGradient id='fade'><stop stop-color='#e74936'/><stop offset='1' stop-color='#e74936' stop-opacity='0'/></linearGradient></defs><rect width='256' height='256' fill='url(#fade)'/>"),
        ("faded-disk", "<defs><radialGradient id='fade'><stop stop-color='blue' stop-opacity='0'/><stop offset='.6' style='stop-opacity:.6;stop-color:red'/><stop offset='1' stop-color='black' stop-opacity='0'/></radialGradient></defs><rect width='230' height='110' fill='url(#fade)' fill-opacity='.6'/>"),
        ("shared-gradient", "<defs xmlns:xlink='http://www.w3.org/1999/xlink'><linearGradient id='swatches'><stop style='stop-color:#1048a9;stop-opacity:1' offset='0'/><stop style='stop-color:#ef9b56;stop-opacity:1' offset='1'/></linearGradient><linearGradient id='sky' gradientUnits='userSpaceOnUse' xlink:href='#swatches' x1='20' y1='30' x2='220' y2='30'/><radialGradient id='glow' xlink:href='#swatches' gradientUnits='userSpaceOnUse' cx='115' cy='165' r='48' fx='115' fy='165'/></defs><g style='fill:url(#sky)'><rect x='20' y='20' width='200' height='70'/><rect x='40' y='110' width='150' height='110' style='fill:url(#glow)'/><rect x='195' y='110' width='25' height='110' style='fill:#1048a9'/></g>"),
        ("use-group", "<g xmlns:xlink='http://www.w3.org/1999/xlink'><defs><g id='badge' transform='translate(8 6)'><rect width='80' height='60'/><g transform='translate(12 10)' fill='white'><path d='M0 0H40V10H0Z'/><path d='M5 20H55V30H5Z'/></g></g></defs><use xlink:href='#badge' x='20' y='20' fill='teal'/><use xlink:href='#badge' fill='purple' transform='translate(110 130) scale(1.25)'/></g>"),
        ("use-isolated", "<g xmlns:xlink='http://www.w3.org/1999/xlink'><g opacity='.4' id='pair'><rect width='90' height='80' fill='red'/><rect width='60' height='60' x='40' y='40' fill='blue'/></g><use xlink:href='#pair' x='130' y='100'/></g>"),
        ("use-def", "<g xmlns:xlink='http://www.w3.org/1999/xlink'><defs><rect id='tile' x='2' y='3' transform='translate(4 10)' width='45' height='32'/></defs><use xlink:href='#tile' fill='red' transform='scale(2)' x='4' y='10'/><use xlink:href='#tile' fill='teal' x='125' y='130'/></g>"),
        ("use-art", "<g xmlns:xlink='http://www.w3.org/1999/xlink'><g transform='translate(40 10)' fill='red'><path id='sail' d='M4 2L24 75H4Z'/></g><use xlink:href='#sail' x='152' y='65' transform='rotate(15 152 65)' fill='purple'/></g>"),
        ("alpha-paints", "<rect x='32' y='32' width='96' height='144' fill='red' fill-opacity='.5' stroke='blue' stroke-width='16' stroke-linejoin='round' stroke-opacity='.125'/><path d='M32 198H206' stroke='black' stroke-opacity='.749' stroke-width='16' fill='none'/>"),
        ("alpha-inherit", "<g fill='blue' style='fill-opacity:.5'><rect x='32' y='32' width='144' height='112' opacity='.7'/><rect x='96' y='96' width='128' height='112'/></g>"),
        ("alpha-gradient", "<defs><linearGradient id='r'><stop stop-color='red' stop-opacity='.5'/><stop offset='1' stop-color='blue'/></linearGradient></defs><rect x='25' y='40' width='200' height='160' fill='url(#r)' fill-opacity='.5'/>"),
        ("use-ramp", "<g xmlns:xlink='http://www.w3.org/1999/xlink'><defs><linearGradient id='r'><stop stop-color='red'/><stop offset='1' stop-color='blue'/></linearGradient><path id='f' fill='url(#r)' d='M0 0H68V132H0Z'/></defs><use xlink:href='#f' x='19' y='15'/><use xlink:href='#f' x='139' y='65' opacity='.5'/></g>"),
        ("dash-line", "<g transform='translate(8,12) scale(1.25)' fill='none' stroke='teal' stroke-width='6' stroke-linecap='round' stroke-linejoin='round' stroke-dasharray='18,12'><path style='stroke-dashoffset:-5' d='M10 100H190'/></g>"),
        ("dash-arch", "<path fill='none' stroke='#0078ff' stroke-width='6' stroke-linecap='round' stroke-linejoin='round' stroke-dasharray='16' stroke-dashoffset='7' d='M12 210C60 -40 196 -40 244 210'/>"),
        ("dash-clip", "<defs><clipPath id='mask'><rect x='12' y='20' width='210' height='210'/></clipPath></defs><g clip-path='url(#mask)' stroke='#243354' stroke-width='8' stroke-linecap='round' stroke-linejoin='round' fill='none' stroke-dasharray='0 24'><path d='M15 20H236V230H15Z'/></g>"),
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
        "rotated-arc": (3500,64), "large-arc": (3500,64), "corrected-arc": (3500,64),
        # Unit-square and user-space paint matrices round differently
        # throughout a color field. Limit every channel to a single level.
        "clip-transform": (0,0), "clip-hole": (0,0),
        "group-opacity": (0,0),
        "transparent-end": (1024**2,1), "faded-disk": (1024**2,1),
        "shared-gradient": (1024**2,1),
        "box-linear": (1024**2,1), "box-radial": (1024**2,1),
        "use-group": (0,0), "use-isolated": (0,0),
        "alpha-paints": (0,0), "alpha-inherit": (258048,1), "alpha-gradient": (512000,1),
        "use-def": (0,0), "use-art": (0,0), "use-ramp": (1024**2,1),
        "dash-line": (1200,48), "dash-arch": (4000,80), "dash-clip": (4000,48),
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
        for body in ("<path d='M0 0L1 1M2 2L3 3'/>", "<path d='M0 0A1 1 0 0 2 2 2'/>",
                     "<path d='M0 0L1 1L2 2'/>", "<metadata id='other'>TU9YSV...stale</metadata><path d='M0 0L1 0L0 1z'/>",
                     "<circle r='1e12'/>", "<polyline points='0 0 1 1 2 2'/>",
                     "<rect width='10' height='10'/><path d='M0 0A3 3 45 0 1 3'/>",
                     "<g transform='scale(2 3)' fill='none' stroke='red' stroke-linecap='round' stroke-linejoin='round'><circle r='1'/></g>"):
            bad = root / "rejected.svg"
            bad.write_text(f"<svg xmlns='{SVG}' width='256' height='256'>{body}</svg>")
            result = subprocess.run([binary, "--convert", str(bad), str(root / "discard.svg")], capture_output=True)
            assert result.returncode != 0, body
        print(f"SVG import PASS: {count} source/real-Inkscape comparisons, max_channel={worst}, changed_total={total_changed}, scratch_peak={peak} bytes")


if __name__ == "__main__":
    main()
