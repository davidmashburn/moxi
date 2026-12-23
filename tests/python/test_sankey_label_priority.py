"""Sankey label priority changes presentation while preserving source geometry."""
import copy

import pytest

from moxi import PlotSpec, plot
from moxi.specialized import layout
from moxi.specialized_c import flow_calendar_labels
from moxi.figure import _LabelAnchor


def dense_sankey(width, height, equal=False):
    weights = [.001, .004, .02, .1, .5, 1, 4, 12, 30, 100]
    columns = dict(source=[], target=[], value=[])
    for i, weight in enumerate(weights):
        for shift in (0, 1):
            columns['source'].append(f'Repeated source name {i:02}')
            columns['target'].append(f'Repeated target name {(i+shift)%10:02}')
            columns['value'].append(1 if equal else weight*(1 if shift == 0 else .1))
    spec = PlotSpec()
    layer = spec.add_catalog_mark('sankey', 'Priority', 'source', 'value', y2_field='target')
    spec.specialize(layer)
    return plot(columns, spec, width=width, height=height)


@pytest.mark.parametrize('width,height,count', [(240,180,3), (320,240,8), (640,480,9)])
def test_dense_sankey_label_priority_preserves_geometry_and_sources(width, height, count):
    chart = dense_sankey(width, height)
    layer = chart.spec.layers[0]
    glyphs = copy.deepcopy(layout(layer, chart.data).glyphs)
    table = copy.deepcopy(chart.table())
    selected = list(chart._plot_labels())
    visible = [label.cell[0] for label in selected]
    candidates = [chart._position_label(text, x, y, _LabelAnchor(align))
                  for text, x, y, align in flow_calendar_labels(layer, chart.data, *chart._layout()[:4])]
    source_indices = [candidates.index(label) for label in selected]
    assert source_indices == sorted(source_indices)
    assert len(visible) == count
    assert 'Repeated source name 00' not in visible
    assert 'Repeated source name 07' in visible
    assert layout(layer, chart.data).glyphs == glyphs
    assert chart.table() == table
    # Repeated exports preserve fitted labels and complete source names.
    assert chart.to_svg() == chart.to_svg()
    assert chart.to_png() == chart.to_png()
    assert any(row['source'] == 'Repeated source name 00' for row in chart.table())


@pytest.mark.parametrize('width,height,count', [(240,180,5), (640,480,20)])
def test_equal_sankey_priorities_are_stable_without_reordering_glyphs(width, height, count):
    chart = dense_sankey(width, height, equal=True)
    layer = chart.spec.layers[0]
    glyphs = copy.deepcopy(layout(layer, chart.data).glyphs)
    expected = [glyph.part[5:] for glyph in glyphs if glyph.part.startswith('node:')]
    for _ in range(2):
        labels = list(flow_calendar_labels(layer, chart.data, *chart._layout()[:4]))
        assert [label[0] for label in labels] == expected
        selected = list(chart._plot_labels())
        assert len(selected) == count
        if width == 240:
            assert [label.cell[0] for label in selected] == [f'Repeated source name {i:02}' for i in range(0,10,2)]
        assert layout(layer, chart.data).glyphs == glyphs
