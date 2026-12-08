"""Validate native path edits, invalidation controls and plot pixels before emitting CSV."""
import csv
from enum import Enum
from pathlib import Path
import sys

from PIL import Image


class Mode(str, Enum):
    REBUILD = "rebuild"
    REUSE = "reuse"
    SPLIT = "split"
    COMBINED = "combined"


def frames(log, mode):
    edits = {}
    samples = []
    for line in log.read_text().splitlines():
        kind, _, payload = line.partition(" ")
        if kind not in ("NATIVE_EDIT", "PATH_FRAME"):
            continue
        fields = dict(item.split("=", 1) for item in payload.split())
        if kind == "NATIVE_EDIT":
            step = int(fields["index"]) + 1
            if step != len(samples) + 1 or step in edits:
                raise ValueError(f"{log}: out-of-order native key")
            edits[step] = int(fields["input_ns"])
            continue
        row = {key: int(value) for key, value in fields.items()}
        step = row["step"]
        rebuild = int(mode is Mode.REBUILD or step > 10)
        batch = 2 if step in (12, 13) else 1
        event_kind = 20 if step == 14 else 3  # Native action or text input
        if (step != len(samples) + 1 or row["scenes"] != 2 * rebuild or row["rasters"] != rebuild
                or row["events"] != batch or row["queue"] != batch
                or (row["first"], row["last"]) != (event_kind, event_kind)):
            raise ValueError(f"{log}: unexpected work or event batch at step {step}: {row}")
        if (row["composites"] < 1 or row["callbacks"] < 1 or row["draw_ns"] <= 0
                or not 0 < row["receipt_ns"] <= min(row["ready_ns"], row["last_draw_ns"])):
            raise ValueError(f"{log}: missing draw or invalid clock at step {step}")
        if mode in (Mode.SPLIT, Mode.COMBINED):
            split = int(mode is Mode.SPLIT)
            expected_draws = 1 + split * rebuild
            if (row["callbacks"] != expected_draws or row["composites"] != expected_draws
                    or row["at_ready"] != split or row["before_wait"] != 1):
                raise ValueError(f"{log}: unexpected publication at step {step}: {row}")
        start = edits.get(step)
        if step <= 10 and (start is None or start > row["receipt_ns"]):
            raise ValueError(f"{log}: missing or late native key at step {step}")
        samples.append(dict(input_ns=start, **row))
    if len(samples) != 14 or len(edits) != 10:
        raise ValueError(f"{log}: incomplete run")
    return samples


def check_pixels(directory, modes):
    captures = {}
    for step in (0, 1, 2, 11, 12, 13, 14):
        for mode in modes:
            with Image.open(directory / mode.value / f"plot-{step}.png") as capture:
                rgba = capture.convert("RGBA")
                pixels = (rgba.size, rgba.tobytes())
            if mode == modes[0]:
                captures[step] = pixels
            elif pixels != captures[step]:
                raise ValueError(f"plot pixels differ between modes at step {step}")
    if len({captures[i] for i in (0, 1, 2, 12)}) != 1 or captures[11] != captures[13]:
        raise ValueError("same plot state produced different pixels")
    if len({captures[i] for i in (0, 11, 14)}) != 3:
        raise ValueError("wide, narrow and imported plots must differ")


def main(directory, modes):
    check_pixels(directory, modes)
    rows = []
    for mode in modes:
        frames(directory / f"{mode.value}-capture.log", mode)
        for pair in range(1, 5):
            for sample in frames(directory / f"{mode.value}-{pair}.log", mode):
                rows.append(dict(mode=mode.value, pair=pair, **sample))
    writer = csv.DictWriter(sys.stdout, fieldnames=rows[0].keys(), lineterminator="\n")
    writer.writeheader()
    writer.writerows(rows)


if __name__ == "__main__":
    main(Path(sys.argv[1]), [Mode(v) for v in sys.argv[2:]] or [Mode.REBUILD, Mode.REUSE])
