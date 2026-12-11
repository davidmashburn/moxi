"""Align a raw native capture to the supplied still using the replay camera."""
import argparse
import math
from pathlib import Path

from PIL import Image, ImageChops, ImageStat


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("origin_x", type=float, help="Window-point x at world (0, 0)")
    parser.add_argument("origin_y", type=float)
    parser.add_argument("zoom", type=float)
    parser.add_argument("--window-width", type=float, default=1180)
    parser.add_argument("--evidence", type=Path, default=Path(__file__).with_name("evidence"))
    args = parser.parse_args()
    reference = Image.open(args.evidence / "reference.png").convert("RGB")
    raw = Image.open(args.evidence / "native-map.png").convert("RGB")
    backing = raw.width / args.window_width
    origin = (args.origin_x * backing, args.origin_y * backing)
    scale = args.zoom * backing
    # The map region can reach beyond the viewport when fit trims whitespace.
    # Paste it onto white before sampling, to exclude the app's chrome.
    left, top = math.floor(origin[0]), math.floor(origin[1])
    out_w = reference.width * scale
    out_h = reference.height * scale
    canvas = Image.new("RGB", (math.ceil(out_w) + 2, math.ceil(out_h) + 2), "white")
    view = tuple(round(v * backing) for v in
                 (20, 100, args.window_width - 20, raw.height / backing - 30))
    canvas.paste(raw.crop(view), (view[0] - left, view[1] - top))
    x, y = origin[0] - left, origin[1] - top
    aligned = canvas.resize(reference.size, Image.Resampling.LANCZOS,
                            box=(x, y, x + out_w, y + out_h))
    aligned.save(args.evidence / "native-aligned.png")
    diff = ImageChops.difference(reference, aligned)
    red, green, blue = diff.split()
    change = ImageChops.lighter(ImageChops.lighter(red, green), blue)
    count = reference.width * reference.height - change.histogram()[0]
    print(f"{count:,} differing pixels out of {reference.width * reference.height:,}; "
          f"mean absolute RGB error {sum(ImageStat.Stat(diff).mean)/3:.2f}/255")


if __name__ == "__main__":
    main()
