"""Extract validated native threshold frames from the experiment's stderr logs."""
import csv
from pathlib import Path
import sys


BOUNDARIES = (
    "input_ns", "receipt_ns", "dispatch_start_ns", "dispatch_end_ns",
    "scene_start_ns", "scene_end_ns", "frame_ready_ns", "draw_start_ns",
    "draw_end_ns",
)


def frames(path):
    samples = []
    edit = None
    for line in path.read_text().splitlines():
        kind, _, payload = line.partition(" ")
        if kind not in ("NATIVE_EDIT", "MOXI_NATIVE_TIMING"):
            continue
        fields = dict(item.split("=", 1) for item in payload.split())
        if kind == "NATIVE_EDIT":
            if edit is not None or int(fields["index"]) != len(samples):
                raise ValueError(f"{path}: missing frame or unexpected edit")
            edit = fields
        elif edit is not None:
            if any(fields[key] != value for key, value in (
                ("first_event", "3"), ("last_event", "3"), ("events", "1"),
                ("queue_depth", "1"),
            )):
                raise ValueError(f"{path}: ambiguous frame for edit {edit['index']}")
            ticks = [int((edit | fields)[key]) for key in BOUNDARIES]
            if ticks != sorted(ticks):
                raise ValueError(f"{path}: unordered clock boundaries")
            samples.append([edit[k] for k in ("index", "width", "height", "scale")] + ticks)
            edit = None
    if len(samples) != 10 or edit is not None:
        raise ValueError(f"{path}: incomplete trace")
    return samples


if __name__ == "__main__":
    if not sys.argv[1:]:
        sys.exit("usage: native-filter-trace.py RUN.log [RUN.log ...]")
    writer = csv.writer(sys.stdout, lineterminator="\n")
    writer.writerow(("run", "edit", "width", "height", "scale", *BOUNDARIES))
    for run, name in enumerate(sys.argv[1:], 1):
        for sample in frames(Path(name)):
            writer.writerow([run, *sample])
