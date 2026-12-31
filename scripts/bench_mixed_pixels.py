"""Summarize mixed_pixels_check binaries, alternating order for paired comparisons."""
import argparse
from pathlib import Path
from statistics import median
import subprocess

# Arguments select the fixed fixtures in tests/vector_editor/mixed_pixels_check.mojo.
CASES = {"--small": (256, 1 << 20), "--million": (1_000_000, 1 << 20),
         "--dense": (1_000_000, 3072)}
PHASES = ("preview", "encode", "commit", "undo", "redo")
RANKS = (50, 95, 99)


def measure(binary, case):
    output = subprocess.check_output([binary, case], text=True)
    *samples, summary = output.splitlines()
    tag, *values = summary.split()
    marks, side, steps, initial, retained, journal, tiles, checksum, replay = map(int, values)
    if (tag != "result" or (marks, side) != CASES[case] or steps != 512
            or len(samples) != steps or min(initial, retained, journal, tiles, checksum, replay) < 0):
        raise ValueError(f"Unexpected {case} summary {summary!r}")
    times = []
    for index, sample in enumerate(samples):
        tag, number, *fields = sample.split()
        row = list(map(int, fields))
        if tag != "ns" or int(number) != index or len(row) != len(PHASES) or min(row) < 0:
            raise ValueError(f"Unexpected sample {sample!r}")
        times.append(row)
    quantiles = []
    for column in zip(*times):
        ordered = sorted(column)
        quantiles.append([ordered[(steps * p - 1) // 100] / 1000 for p in RANKS])
    return (initial, retained, journal, tiles, checksum), quantiles, replay / 1_000_000


def compare(binaries, runs):
    for case in CASES:
        reference = None
        results = {label: [] for label in binaries}
        for iteration in range(runs):
            order = list(binaries)
            if iteration % 2:
                order.reverse()
            for label in order:
                signature, times, replay = measure(binaries[label], case)
                if reference is None:
                    reference = signature
                elif signature != reference:
                    raise ValueError(f"{case} {label} run {iteration + 1} differs from the first run")
                results[label].append((times, replay))
        print(case, "initial_B retained_B patch_B tile_B checksum", *reference)
        for label, rows in results.items():
            print(label, "median replay ms", f"{median(row[1] for row in rows):.3f}")
            for i, phase in enumerate(PHASES):
                stats = [median(row[0][i][j] for row in rows) for j in range(len(RANKS))]
                print(f"  {phase} µs p50/p95/p99", *(f"{v:g}" for v in stats))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", type=Path)
    parser.add_argument("--before", type=Path)
    parser.add_argument("--runs", type=int, default=10)
    args = parser.parse_args()
    if args.runs < 1:
        parser.error("--runs must be positive")
    binaries = {}
    if args.before:
        binaries["before"] = args.before.resolve(strict=True)
    binaries["current"] = args.binary.resolve(strict=True)
    compare(binaries, args.runs)


if __name__ == "__main__":
    main()
