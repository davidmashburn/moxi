"""Validated value boundary consumed by the Mojo graphics host."""

import json
import math
from dataclasses import dataclass
from enum import IntEnum
from numbers import Integral, Real
from uuid import uuid4

from .data import DataTable


class ColumnKind(IntEnum):
    FLOAT32 = 1
    INT64 = 2
    BOOL = 3
    STRING = 4
    FLOAT64 = 7


@dataclass(frozen=True, init=False)
class PlotSnapshot:
    """An owned, immutable native plot prepared once for repeated builds.

    ``PlotSnapshot(spec, data)`` copies the specification and cells. Later
    edits to either input do not affect this value; create another snapshot
    when the data changes. Reusing it avoids per-cell conversion and JSON
    serialization during unrelated component rebuilds.
    """

    title: str
    _payload: tuple

    def __init__(self, spec, data):
        from .spec import PlotSpec
        if not isinstance(spec, PlotSpec):
            raise TypeError("PlotSnapshot requires a PlotSpec")
        object.__setattr__(self, "title", spec.title)
        object.__setattr__(self, "_payload", _prepare_plot(
            spec, data, signature=f"snapshot:{uuid4().hex}"))


def plot_payload(node):
    """Freeze data for a native table and an exact cache comparison.

    Missing and nonfinite numeric cells remain invalid in Mojo. Native x/y
    convenience columns are float32; named fields retain integer, boolean,
    string or float64 values. Row keys are stable zero-based row positions.
    """
    if isinstance(node.plot, PlotSnapshot):
        return node.plot._payload
    return _prepare_plot(node.plot, node.data)


def _prepare_plot(spec, data, signature=None):
    table = data if isinstance(data, DataTable) else DataTable(data)
    columns = dict(table.columns)
    columns.setdefault("x", [None] * table.row_count)
    columns.setdefault("y", [None] * table.row_count)
    result = []
    for name, values in columns.items():
        present = [value for value in values if value is not None]
        if name in ("x", "y"):
            if not all(isinstance(value, Real) for value in present):
                raise TypeError("native x/y columns must be numeric; use named fields for categories")
            kind = ColumnKind.FLOAT32
        elif present and all(isinstance(value, bool) for value in present):
            kind = ColumnKind.BOOL
        elif present and all(isinstance(value, Integral) for value in present):
            kind = ColumnKind.INT64
        elif all(isinstance(value, Real) for value in present):
            kind = ColumnKind.FLOAT64
        elif all(isinstance(value, str) for value in present):
            kind = ColumnKind.STRING
        else:
            raise TypeError(f"unsupported or mixed native plot column {name!r}")
        cells = []
        for value in values:
            valid = value is not None
            if kind in (ColumnKind.FLOAT32, ColumnKind.FLOAT64):
                value = float(value) if valid else 0.0
                valid = valid and math.isfinite(value)
                if valid and kind is ColumnKind.FLOAT32 and abs(value) > 3.4028234663852886e38:
                    raise ValueError(f"native float32 value out of range in {name!r}")
                value = value if valid else 0.0
            elif kind is ColumnKind.INT64:
                value = int(value) if valid else 0
                if not -(2**63) <= value < 2**63:
                    raise ValueError(f"native int64 value out of range in {name!r}")
            elif kind is ColumnKind.BOOL:
                value = bool(value) if valid else False
            else:
                value = value if valid else ""
            cells.append((valid, value))
        result.append((name, kind, tuple(cells)))
    document = spec.to_json()
    if signature is None:
        signature = json.dumps((document, result), ensure_ascii=False,
                               allow_nan=False, separators=(",", ":"))
    return document, tuple(result), table.row_count, signature
