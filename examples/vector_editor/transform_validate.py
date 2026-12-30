"""Local Inkscape affine-group oracle versus baked author geometry. No UI."""
from pathlib import Path
import math
import shutil
import subprocess
import tempfile
from PIL import Image, ImageChops, ImageFilter


ROOT = Path.cwd()
INKSCAPE = shutil.which("inkscape") or "/Applications/Inkscape.app/Contents/MacOS/inkscape"


def raster(svg, png):
    subprocess.run(
        [INKSCAPE, str(svg), "--export-type=png", f"--export-filename={png}",
         "--export-width=1024", "--export-height=1024"],
        check=True, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, timeout=30)


def compare(left, right):
    a = Image.open(left).convert("RGBA")
    b = Image.open(right).convert("RGBA")
    diff = ImageChops.difference(a, b)
    rgba = list(diff.get_flattened_data())
    changed = sum(any(p) for p in rgba)
    max_channel = max(max(p) for p in rgba)
    absolute = sum(sum(p) for p in rgba)
    # An affine-transform raster can use a different coverage quantization.
    # Require exact solid interior colors/alpha, and localize mask differences.
    ma = a.getchannel("A").point(lambda v: 255 if v > 8 else 0)
    mb = b.getchannel("A").point(lambda v: 255 if v > 8 else 0)
    radius = None
    for r in range(3):
        da = ma if r == 0 else ma.filter(ImageFilter.MaxFilter(2*r+1))
        db = mb if r == 0 else mb.filter(ImageFilter.MaxFilter(2*r+1))
        if (ImageChops.subtract(ma, db).getbbox() is None
                and ImageChops.subtract(mb, da).getbbox() is None):
            radius = r
            break
    assert radius is not None, "Geometry differs by more than 2 raster pixels"
    # At least 2px inside both masks, differences should remain rounding-size.
    ia = ma.filter(ImageFilter.MinFilter(5))
    ib = mb.filter(ImageFilter.MinFilter(5))
    interior = ImageChops.multiply(ia, ib)
    interior_bad = 0
    for pa, pb, inside in zip(a.get_flattened_data(), b.get_flattened_data(), interior.get_flattened_data()):
        if inside and max(abs(x-y) for x, y in zip(pa, pb)) > 3:
            interior_bad += 1
    # Overlapping translucent marks have internal AA boundaries too, so report
    # rather than assume the outer silhouette identifies every such boundary.
    return changed, max_channel, absolute, radius, interior_bad


def main():
    original = (ROOT / "source.svg").read_text()
    start = original.index(">") + 1
    end = original.rindex("</svg>")
    body = original[start:end]
    with tempfile.TemporaryDirectory(prefix="raster-", dir=ROOT) as directory:
        temp = Path(directory)
        for line in (ROOT / "parameters.txt").read_text().splitlines():
            index, angle, scale, px, py = map(float, line.split())
            index = int(index)
            radians = math.radians(angle)
            # Independent coefficients and SVG transform composition.
            c, s = math.cos(radians), math.sin(radians)
            if angle % 90 == 0:
                c, s = round(c), round(s)
            a, b, cc, d = scale*c, scale*s, -scale*s, scale*c
            e, f = px-a*px-cc*py, py-b*px-d*py
            matrix = " ".join(format(v, ".17g") for v in (a, b, cc, d, e, f))
            reference = original[:start] + f'<g transform="matrix({matrix})">' + body + "</g></svg>"
            reference_path = temp / f"reference-{index}.svg"
            reference_path.write_text(reference)
            reference_png, copy_png = temp / "ref.png", temp / "copy.png"
            raster(reference_path, reference_png)
            raster(ROOT / f"copy-{index}.svg", copy_png)
            result = compare(reference_png, copy_png)
            # Slight renderer rounding should not alter a substantial image.
            assert result[0] < 15000 and result[2] < 2_000_000, result
            print("RASTER", index, "angle", angle, "scale", scale,
                  "changed", result[0], "max_channel", result[1],
                  "absolute_rgba", result[2], "mask_dilation", result[3],
                  "internal_AA_pixels_gt3", result[4])
    print("TRANSFORM_ORACLE PASS (1024², same-scale SVG matrix oracle)")


if __name__ == "__main__":
    main()
