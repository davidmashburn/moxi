"""Compare two opaque UI captures and optional JSON state at a replay checkpoint."""

import argparse
import json
from pathlib import Path
import sys

from PIL import Image, ImageChops


def opaque_rgb(path):
    with Image.open(path) as image:
        rgba = image.convert("RGBA")
        if rgba.getchannel("A").getextrema()[0] != 255:
            raise ValueError(f"{path} contains transparency; capture against the actual backdrop")
        return rgba.convert("RGB")


def compare_pixels(reference, candidate):
    if reference.size != candidate.size:
        return {"referenceSize": reference.size, "candidateSize": candidate.size}
    diff = ImageChops.difference(reference, candidate)
    red, green, blue = diff.split()
    magnitude = ImageChops.lighter(ImageChops.lighter(red, green), blue)
    total = magnitude.width * magnitude.height
    return {
        "totalPixels": total,
        "differentPixels": total - magnitude.histogram()[0],
        "maxChannelDifference": magnitude.getextrema()[1],
        "differenceBox": magnitude.getbbox(),
    }


def canonical_state(path):
    # Preserve JSON types, array order and nested values. Object key order is immaterial.
    return json.dumps(json.loads(path.read_text(encoding="utf-8")), sort_keys=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("reference", type=Path)
    parser.add_argument("candidate", type=Path)
    parser.add_argument("--state", nargs=2, metavar=("REFERENCE_JSON", "CANDIDATE_JSON"), type=Path)
    parser.add_argument("--max-different-pixels", type=int, default=0)
    parser.add_argument("--max-channel-difference", type=int, default=0)
    args = parser.parse_args()
    if args.max_different_pixels < 0 or not 0 <= args.max_channel_difference <= 255:
        parser.error("pixel count must be nonnegative and channel difference must be in [0, 255]")
    try:
        result = compare_pixels(opaque_rgb(args.reference), opaque_rgb(args.candidate))
        passed = ("differentPixels" in result
                  and result["differentPixels"] <= args.max_different_pixels
                  and result["maxChannelDifference"] <= args.max_channel_difference)
        if args.state:
            result["stateMatches"] = canonical_state(args.state[0]) == canonical_state(args.state[1])
            passed = passed and result["stateMatches"]
    except (OSError, ValueError) as error:
        parser.exit(2, f"{error}\n")
    result["passed"] = passed
    print(json.dumps(result))
    return 0 if passed else 1


if __name__ == "__main__":
    sys.exit(main())
