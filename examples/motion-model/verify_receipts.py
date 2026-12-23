"""Independent Python oracle: compare emitted frozen rows to analytic response laws."""
from __future__ import annotations
import json
import math
from pathlib import Path
import subprocess
import sys


def response(peak: int, eighths: int, time: float) -> float:
    if time <= 0 or time >= 2:
        return 0.0
    turn = eighths / 8
    if time < turn:
        return peak * math.sin(math.pi * time / (2 * turn))
    return peak * math.cos(math.pi * (time - turn) / (2 * (2 - turn)))


def rms(values: list[float]) -> float:
    return math.sqrt(sum(x * x for x in values) / len(values))


def close(actual: float, expected: float) -> None:
    assert math.isclose(actual, expected, rel_tol=1e-12, abs_tol=1e-10), (actual, expected)


def verify(binary: Path, output: Path, name: str, arguments: list[str], target: list[float]) -> dict:
    report = subprocess.check_output([str(binary), *arguments], text=True)
    (output / f"{name}.txt").write_text(report)
    fields = {line.split()[0]: line.split()[1:] for line in report.splitlines() if line.strip()}
    before = tuple(map(int, fields["BEFORE"][:2]))
    assert before == (45, 8)
    grid = []
    for peak in range(20, 81, 5):
        for eighths in range(4, 13):
            errors = [response(peak, eighths, i / 4) - target[i] for i in range(9)]
            grid.append((rms(errors), peak, eighths))
    grid.sort()  # all fixtures have distinct top-three RMS values
    assert fields["SCOPE"][:3] == ["117", "of", "117"]
    before_errors = [response(*before, i / 4) - target[i] for i in range(9)]
    close(float(fields["RMS_BEFORE"][0]), rms(before_errors))
    rows = [line.split()[1:] for line in report.splitlines() if line.startswith("KNOT ")]
    assert [int(row[0]) for row in rows] == list(range(9))
    proposed = None
    if "PROPOSED" in fields:
        rank = int(arguments[0]) if arguments else 0
        valid = [choice for choice in grid if choice[0] <= 6][:3]
        proposed = tuple(map(int, fields["PROPOSED"][:2]))
        assert proposed == valid[rank][1:]
        after_errors = [response(*proposed, i / 4) - target[i] for i in range(9)]
        close(float(fields["RMS_PROPOSED"][0]), rms(after_errors))
        assert "preview only; implementation and history unchanged" in report
    else:
        assert grid[0][0] > 6
        close(float(fields["BEST_GRID_RMS"][0]), grid[0][0])
        assert "no claim of impossibility outside it" in report
    for i, row in enumerate(rows):
        values = list(map(float, row[1:]))
        expected = [i / 4, target[i], response(*before, i / 4), before_errors[i]]
        if proposed is not None:
            expected += [response(*proposed, i / 4), after_errors[i]]
        assert len(values) == len(expected)
        for actual, wanted in zip(values, expected):
            close(actual, wanted)
    result = {"case": name, "before_rms": rms(before_errors), "before_pair": before}
    if proposed is not None:
        result.update(proposed_pair=proposed, proposed_rms=rms(after_errors), max_knot_error=max(map(abs, after_errors)))
    else:
        result.update(best_grid_rms=grid[0][0], outcome="failed finite grid")
    return result


def main() -> None:
    binary = Path(sys.argv[1]).resolve()
    output = Path(sys.argv[2]).resolve()
    output.mkdir(parents=True, exist_ok=True)
    default = [response(60, 6, i / 4) for i in range(9)]
    results = [verify(binary, output, f"default-{rank}", [str(rank)], default) for rank in range(3)]
    spike = [0.0, 30.0, 52.0, 72.0, 57.0, 49.0, 35.0, 19.0, 0.0]
    results.append(verify(binary, output, "passing-rms-local-miss", ["0", *map(lambda x: str(int(x)), spike[1:-1])], spike))
    assert results[-1]["proposed_rms"] < 6 < results[-1]["max_knot_error"]
    failed = [0.0, 30.0, 52.0, 120.0, 57.0, 49.0, 35.0, 19.0, 0.0]
    results.append(verify(binary, output, "failed-grid", ["0", *map(lambda x: str(int(x)), failed[1:-1])], failed))
    for invalid in (["3"], ["0", "121", "0", "0", "0", "0", "0", "0"]):
        attempt = subprocess.run([str(binary), *invalid], stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        assert attempt.returncode != 0
    (output / "oracle-summary.json").write_text(json.dumps(results, indent=2) + "\n")
    print("PASS independent oracle: five reports, 45 knot rows, full 117-pair grid each; invalid CLI refused")
    for result in results:
        print(json.dumps(result, sort_keys=True))


if __name__ == "__main__":
    main()
