"""Zero-weight Sankey edges retain identity without an interactive ribbon."""
import math
import sys

import pytest

from moxi import PlotSpec, plot
from moxi.specialized import layout


def sankey(source, target, weights):
    spec = PlotSpec()
    layer = spec.add_catalog_mark('sankey', 'Flow', 'source', 'value', y2_field='target')
    spec.specialize(layer)
    return plot(dict(source=source, target=target, value=weights), spec, width=240, height=180)


@pytest.mark.parametrize('scale', [math.ulp(0.), 1., sys.float_info.max / 2])
@pytest.mark.parametrize('long_edge', [False, True])
@pytest.mark.parametrize('tolerance', [0, 6])
def test_zero_weight_ribbons_never_become_hit_targets(scale, long_edge, tolerance):
    if long_edge:
        source, target, weights, xs = ['A', 'B', 'A'], ['B', 'C', 'C'], [scale, scale, 0], [.26, .74]
    else:
        source, target, weights, xs = ['A', 'A'], ['B', 'B'], [scale, 0], [.5]
    chart = sankey(source, target, weights)
    zero_row = len(weights) - 1
    left, top, width, height, *_ = chart._layout()
    for positive_row, x in enumerate(xs):
        hit = chart.hit_test(left + x * width, top + height, tolerance=tolerance)
        assert hit is None or hit['row_index'] != zero_row
        interior = chart.hit_test(left + x * width, top + height / 2, tolerance=0)
        assert interior and interior['row_index'] == positive_row
        assert interior['source_rows'] == [positive_row]
    result = layout(chart.spec.layers[0], chart.data)
    assert not any(g.part == 'flow' and g.row == zero_row for g in result.glyphs)
    assert [row['row_index'] for row in chart.table()] == list(range(len(weights)))
    assert any(zero_row in g.source_rows for g in result.glyphs if g.part.startswith('node:'))


def test_zero_parallel_edge_preserves_positive_geometry_and_exports():
    control = sankey(['A'], ['B'], [1])
    chart = sankey(['A', 'A'], ['B', 'B'], [1, 0])
    flows = lambda f: [g for g in layout(f.spec.layers[0], f.data).glyphs if g.part == 'flow']
    assert flows(chart) == flows(control)
    assert chart.to_svg() == control.to_svg()
    assert chart.to_png() == control.to_png()
    assert chart.to_pdf() == control.to_pdf()
