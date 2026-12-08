"""Check the paired frame records and pixel captures, then emit the samples."""
import csv
from hashlib import sha256
from pathlib import Path
import runpy
import sys

from PIL import Image

trace = runpy.run_path(str(Path(__file__).with_name("native-filter-trace.py")))
BOUNDARIES = trace["BOUNDARIES"]
PARTS = (
    "custom_start", "raster_start", "rect_start", "rect_end", "raster_end",
    "composite_start", "composite_end", "custom_end",
)


def draw_records(path):
    """Join each parts record to the immediately preceding native frame."""
    records = {}
    previous = ""
    for line in path.read_text().splitlines():
        if line.startswith("DRAW_PARTS "):
            if not previous.startswith("MOXI_NATIVE_TIMING "):
                raise ValueError(f"{path}: unexpected parts record")
            frame = dict(item.split("=") for item in previous.split()[1:])
            parts = dict(item.split("=") for item in line.split()[1:])
            key = int(frame["draw_end_ns"])
            if key in records:
                raise ValueError(f"{path}: duplicate frame")
            records[key] = parts
        previous = line
    return records


def compare_pixels(directory):
    hashes = []
    for state in ("narrow", "wide"):
        def pixels(mode):
            with Image.open(directory / f"{mode}-images" / f"{state}.png") as image:
                if image.size != (2360, 1640):
                    raise ValueError(f"{state}: unexpected capture dimensions {image.size}")
                return image.convert("RGBA").tobytes()
        ordinary = pixels("ordinary")
        if ordinary != pixels("parts"):
            raise ValueError(f"{state}: captured pixels differ")
        digest = sha256(ordinary).hexdigest()
        hashes.append(digest)
        print(f"{state} RGBA SHA256 {digest}", file=sys.stderr)
    if hashes[0] == hashes[1]:
        raise ValueError("both thresholds produced identical captures")


def main(directory):
    compare_pixels(directory)
    samples = []
    for pair in range(1, 5):
        for mode in ("ordinary", "parts"):
            path = directory / f"{mode}-{pair}.log"
            records = draw_records(path)
            for frame in trace["frames"](path):
                if frame[1:4] != ["1180", "820", "2.0"]:
                    raise ValueError(f"{path}: unexpected viewport")
                row = [pair, mode, *frame]
                if mode == "ordinary":
                    if records:
                        raise ValueError(f"{path}: unexpected instrumentation")
                    samples.append(row + [""] * (len(PARTS) + 1))
                    continue
                parts = records[frame[-1]]
                if any(parts[k] != "1" for k in ("custom_calls", "raster_calls", "slices")):
                    raise ValueError(f"{path}: expected one rebuilt plot layer and one slice")
                ticks = [frame[-2], *[int(parts[k]) for k in PARTS], frame[-1]]
                if ticks != sorted(ticks):
                    raise ValueError(f"{path}: unordered drawing timestamps")
                samples.append(row + ticks[1:-1] + [int(parts["rectangles"])])
    writer = csv.writer(sys.stdout, lineterminator="\n")
    writer.writerow(("pair", "mode", "edit", "width", "height", "scale",
                     *BOUNDARIES, *PARTS, "rectangles"))
    writer.writerows(samples)


if __name__ == "__main__":
    main(Path(sys.argv[1]))
