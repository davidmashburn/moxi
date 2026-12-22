"""Scientific meaning of contour colors, labels, and exported descriptions."""
from copy import deepcopy
import json
from sys import float_info
from pathlib import Path
from xml.etree import ElementTree as ET

import pytest

from moxi import PlotSpec, plot
from moxi.specialized import layout

ROOT = Path(__file__).resolve().parents[2]


def figure(family, payload=None):
    if payload is None:
        filename = ROOT/('tests/fixtures/wave_c/cases.json' if family == 'tricontour'
                         else 'tests/fixtures/wave_b/'+family+'.json')
        payload = json.loads(filename.read_text())
        if family == 'tricontour':
            payload = payload[family]
    spec = PlotSpec()
    identity = spec.add_catalog_mark(family, family, payload['x'], payload['y'],
                                     **payload.get('channels', {}))
    spec.specialize(identity, **payload.get('layout', {}))
    return plot(payload['columns'], spec), payload


@pytest.mark.parametrize('family', ['contour', 'contourf', 'tricontour'])
def test_scalar_values_have_consistent_distinct_colors_and_numeric_labels(family):
    f, _ = figure(family)
    glyphs = layout(f.spec.layers[0], f.data).glyphs
    groups = {}
    for glyph in glyphs:
        assert glyph.label.startswith('z ')
        groups.setdefault(glyph.label, set()).add(glyph.color)
    assert len(groups) == {'contour': 7, 'contourf': 8, 'tricontour': 3}[family]
    assert all(len(colors) == 1 for colors in groups.values())
    colors = [next(iter(colors)) for colors in groups.values()]
    assert len(set(colors)) == len(groups)
    # Higher scalar values must be distinguishable by brightness as well as hue.
    brightness = [.2126*r+.7152*g+.0722*b for r,g,b,_ in colors]
    assert brightness == sorted(brightness)
    exported = ET.fromstring(f.to_svg())
    titles = [e.text for e in exported.iter() if e.tag.endswith('}title')]
    assert titles == [g.label for g in glyphs]
    descriptions = [row for row in f.accessibility() if row['role'] == 'glyph']
    assert [row['label'] for row in descriptions] == [g.label for g in glyphs]
    assert all(row['source_rows'] for row in descriptions)


def test_tricontour_color_depends_on_level_not_triangle_vertex_order():
    f, original = figure('tricontour')
    changed = deepcopy(original)
    changed['layout']['triangles'] = [t[1:]+t[:1] for t in changed['layout']['triangles']]
    other, _ = figure('tricontour', changed)
    def colors(fig):
        return {g.label:g.color for g in layout(fig.spec.layers[0], fig.data).glyphs}
    assert colors(f) == colors(other)


def test_filled_band_labels_identify_half_open_ownership_and_final_maximum():
    f, payload = figure('contourf')
    labels = list(dict.fromkeys(g.label for g in layout(f.spec.layers[0], f.data).glyphs))
    assert labels[0].startswith(f'z in [{min(payload["columns"]["z"]):g}, ')
    assert all(label.endswith(')') for label in labels[:-1])
    assert labels[-1].endswith(f', {max(payload["columns"]["z"]):g}]')


def test_scalar_field_label_is_escaped_in_svg():
    _, payload = figure('contour')
    payload = deepcopy(payload)
    field = 'z<&"'
    payload['columns'][field] = payload['columns'].pop('z')
    payload['channels']['y2_field'] = field
    f, _ = figure('contour', payload)
    root = ET.fromstring(f.to_svg())
    assert all(e.text.startswith(field+' = ') for e in root.iter() if e.tag.endswith('}title'))


@pytest.mark.parametrize('triangle', [[0, 1, 2], [0, 2, 1], [2, 0, 1]])
def test_tricontour_vertex_touch_is_not_a_selectable_segment(triangle):
    # Reconstructing 0.1 from the far end of an edge loses precision.
    # The next level is very close, but its segment must survive.
    payload = dict(x='x', y='y', columns=dict(x=[.1, 1, 3], y=[.1, 0, 3], z=[0, 2, 2]),
                   layout=dict(series_fields=['z'], triangles=[triangle], levels=[0, 1e-6, 2]))
    f, _ = figure('tricontour', payload)
    glyph, = layout(f.spec.layers[0], f.data).glyphs
    assert glyph.row == triangle[0]
    assert glyph.source_rows == tuple(triangle)
    a, b = sorted((glyph.bounds[:2], glyph.bounds[2:]))
    assert a == pytest.approx((.10000045, .09999995), abs=1e-14)
    assert b == pytest.approx((.10000145, .10000145), abs=1e-14)


def test_tricontour_exact_vertex_on_a_crossing_and_shared_edge():
    payload = dict(x='x', y='y', columns=dict(x=[.1, 1, 3], y=[.1, 0, 3], z=[0, -2, 2]),
                   layout=dict(series_fields=['z'], triangles=[[0, 1, 2]], levels=[0]))
    f, _ = figure('tricontour', payload)
    glyph, = layout(f.spec.layers[0], f.data).glyphs
    assert {glyph.bounds[:2], glyph.bounds[2:]} == {(.1, .1), (2, 1.5)}

    # Two high opposite vertices give the level edge two distinct owners.
    payload['columns'] = dict(x=[.1, 1, 3, 0], y=[.1, 0, 3, -1], z=[0, 0, 2, 1])
    payload['layout']['triangles'] = [[0, 1, 2], [1, 0, 3]]
    f, _ = figure('tricontour', payload)
    glyphs = layout(f.spec.layers[0], f.data).glyphs
    assert [(g.row, g.source_rows) for g in glyphs] == [(0, (0, 1, 2)), (1, (1, 0, 3))]
    for g in glyphs:
        assert {g.bounds[:2], g.bounds[2:]} == {(.1, .1), (1, 0)}


def test_tricontour_supplied_diagonal_controls_pairing():
    # The same four boundary crossings pair differently on the two legal
    # triangulations. Comparing only the set of endpoints misses this.
    columns = dict(x=[0, 5, 4, -1], y=[0, 0, 4, 3], z=[-2, 5, -1, 2])
    ab, bc, cd, da = (10/7, 0), (25/6, 10/3), (7/3, 11/3), (-.5, 1.5)
    for triangles, pairs in [
        ([[0, 1, 2], [0, 2, 3]], [(ab, bc), (cd, da)]),
        ([[0, 1, 3], [1, 2, 3]], [(ab, da), (bc, cd)]),
    ]:
        payload = dict(x='x', y='y', columns=columns,
                       layout=dict(series_fields=['z'], triangles=triangles, levels=[0]))
        f, _ = figure('tricontour', payload)
        glyphs = layout(f.spec.layers[0], f.data).glyphs
        assert len(glyphs) == 2
        by_source = {g.source_rows: g for g in glyphs}
        for triangle, pair in zip(triangles, pairs):
            glyph = by_source[tuple(triangle)]
            assert glyph.row == triangle[0]
            ends = sorted((glyph.bounds[:2], glyph.bounds[2:]))
            for actual, expected in zip(ends, sorted(pair)):
                assert actual == pytest.approx(expected)


@pytest.mark.parametrize('triangle', [[0, 1, 2], [2, 1, 0]])
@pytest.mark.parametrize('low, high, level, fraction', [
    (-1e308, 1e308, 0, .5),
    (-1.7e308, 1e308, 8e307, 25/27),
    (-float_info.max, float_info.max, 1e308, .5 + 5e307/float_info.max),
    (-1e-300, 1e-300, 0, .5),
])
def test_tricontour_finite_scalar_spans(triangle, low, high, level, fraction):
    # The affine field depends only on x. Both endpoints must have the same x.
    payload = dict(x='x', y='y', columns=dict(x=[0, 1, 0], y=[0, 0, 1], z=[low, high, low]),
                   layout=dict(series_fields=['z'], triangles=[triangle], levels=[level]))
    f, _ = figure('tricontour', payload)
    glyph, = layout(f.spec.layers[0], f.data).glyphs
    assert glyph.row == triangle[0]
    assert glyph.source_rows == tuple(triangle)
    x, y, x2, y2 = glyph.bounds
    assert (x, x2) == pytest.approx((fraction, fraction), abs=1e-15)
    assert sorted([y, y2]) == pytest.approx([0, 1-fraction], abs=1e-15)
    assert glyph.color[0] == pytest.approx(.18 + .80*fraction)
