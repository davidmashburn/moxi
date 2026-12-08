"""Check native sort batches, plot work and captured pixels before writing timings."""
import csv
from enum import IntEnum
from pathlib import Path
import sys

from PIL import Image


class EventKind(IntEnum):
    POINTER_DOWN = 1
    KEY_DOWN = 2
    TEXT_INPUT = 3
    POINTER_UP = 5
    ACTION = 20


def events(step):
    if step <= 10:
        return (EventKind.POINTER_DOWN, EventKind.POINTER_UP)
    return {
        11: (EventKind.ACTION, EventKind.TEXT_INPUT),
        12: (EventKind.TEXT_INPUT, EventKind.ACTION),
        13: (EventKind.POINTER_DOWN,),
        14: (EventKind.POINTER_UP,),
        15: (EventKind.KEY_DOWN,),
        16: (EventKind.ACTION,),
    }[step]


def samples(log, forced):
    rows = []
    for line in log.read_text().splitlines():
        if not line.startswith("PATH_FRAME "):
            continue
        fields = dict(item.split("=") for item in line.split()[1:])
        row = {key: int(value) for key, value in fields.items()}
        step = len(rows) + 1
        batch = events(step)
        builds = int(forced or step in (11, 12))
        if (row["step"] != step or row["events"] != len(batch) or row["queue"] != len(batch)
                or (row["first"], row["last"]) != (batch[0], batch[-1])
                or row["scenes"] != 2 * builds or row["rasters"] != builds
                or row["callbacks"] != 1 or row["composites"] != 1
                or row["before_wait"] != 1 or row["at_ready"] != 0
                or not 0 < row["receipt_ns"] <= row["ready_ns"] <= row["last_draw_ns"]):
            raise ValueError(f"{log}: unexpected work at step {step}: {row}")
        rows.append(row)
    if len(rows) != 16:
        raise ValueError(f"{log}: expected 16 frames, found {len(rows)}")
    return rows


def pixels(file):
    with Image.open(file) as img:
        return img.size, img.convert("RGBA").tobytes()


def main(directory):
    captures = {}
    for step in (0, 1, 2, 11, 12, 13, 14, 15, 16):
        name = f"plot-{step}.png"
        expected = pixels(directory / "rebuild" / name)
        if pixels(directory / "reuse" / name) != expected:
            raise ValueError(f"plot pixels differ at step {step}")
        captures[step] = expected
    if (len({captures[i] for i in (0, 1, 2, 12, 13, 14, 15, 16)}) != 1
            or captures[11] == captures[0]):
        raise ValueError("unexpected plot change across a sort or filter edit")
    for step in (1, 2, 11, 12):
        name = f"table-{step}.png"
        if pixels(directory / "rebuild" / name) != pixels(directory / "reuse" / name):
            raise ValueError(f"visible table pixels differ at step {step}")
    if pixels(directory / "reuse/table-1.png") == pixels(directory / "reuse/table-2.png"):
        raise ValueError("visible rows did not change after reversing the sort")
    rows = []
    for mode, forced in (("rebuild", True), ("reuse", False)):
        samples(directory / f"{mode}-capture.log", forced)
        for pair in range(1, 5):
            for row in samples(directory / f"{mode}-{pair}.log", forced):
                rows.append(dict(mode=mode, pair=pair, **row))
    writer = csv.DictWriter(sys.stdout, fieldnames=rows[0], lineterminator="\n")
    writer.writeheader()
    writer.writerows(rows)


if __name__ == "__main__":
    main(Path(sys.argv[1]))
