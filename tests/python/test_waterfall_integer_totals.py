"""Exact integer waterfall balances and unchanged binary64 controls."""
import sys
import pytest
from moxi import PlotSpec, plot
from moxi.specialized import GlyphKind, layout


def waterfall(values, with_totals=True):
    spec = PlotSpec("integer balances")
    ident = spec.add_catalog_mark("waterfall", x_field="category", y_field="value")
    spec.specialize(ident, **({"total_field": "total"} if with_totals else {}))
    data = {"category": ["same"]*len(values), "value": values}
    if with_totals:
        data["total"] = [i in (0, len(values)-1) for i in range(len(values))]
    return plot(data, spec, width=320, height=240)


@pytest.mark.parametrize("values,expected", [
    ([2**53+1, -(2**53), 0], [2**53+1, 1, 1]),
    ([2**63-1, -2**63, 0], [2**63-1, -1, -1]),
    ([10**100+37, -10**100, 0], [10**100+37, 37, 37]),
])
@pytest.mark.parametrize("with_totals", [False, True])
def test_integer_cancellation_preserves_exact_balances_and_row_identity(values, expected, with_totals):
    figure = waterfall(values, with_totals)
    rows = figure.table()
    assert [row["value"] for row in rows] == values
    assert [row["end"] for row in rows] == expected
    assert [row["start"] for row in rows] == ([0, expected[0], 0] if with_totals else [0, *expected[:-1]])
    assert [row["end"] for row in figure.accessibility() if row["role"] == "row"] == expected
    raw = layout(figure.spec.layers[0], figure.data)
    for glyph in raw.glyphs:
        if glyph.part == "connector":
            assert not glyph.interactive
            assert glyph.bounds[1] == glyph.bounds[3] == expected[glyph.row-1]
        elif glyph.kind is GlyphKind.RECT:
            assert glyph.bounds[3] == expected[glyph.row]
    for _, glyph in figure._render_geometries():
        if not glyph.interactive:
            continue
        a,b,c,d,_ = glyph.rects[0]
        hit = figure.hit_test((a+c)/2, (b+d)/2, 0)
        assert hit is not None and hit["row_index"] == glyph.source_row
        assert figure.data.column("value")[hit["row_index"]] == values[glyph.source_row]


def test_checkpoint_keeps_its_own_delta_and_does_not_reset_running_sum():
    figure = waterfall([20, 8, -5, 2])
    rows = figure.table()
    assert [row["end"] for row in rows] == [20, 28, 23, 25]
    assert [row["start"] for row in rows] == [0, 20, 28, 0]


@pytest.mark.parametrize("values,expected", [
    ([float(2**53+1), float(-(2**53)), 0.0], [float(2**53), 0.0, 0.0]),
    ([1.0, 1e16, -1e16], [1.0, 1e16, 0.0]),
    ([2**53+1, 0.0, -(2**53)], [2**53+1, float(2**53), 0.0]),
])
def test_float_and_mixed_prefixes_keep_sequential_binary64_behavior(values, expected):
    assert [r["end"] for r in waterfall(values).table()] == expected


@pytest.mark.parametrize("values", [
    [1e308, 1e308, -1e308],
    [10**308, 10**308, -(10**308)],
    [sys.float_info.max, sys.float_info.max, -sys.float_info.max],
    [int(sys.float_info.max), int(sys.float_info.max), -int(sys.float_info.max)],
])
def test_unrepresentable_prefix_is_a_finite_endpoint_validation_error(values):
    with pytest.raises(ValueError, match="finite"):
        waterfall(values)
