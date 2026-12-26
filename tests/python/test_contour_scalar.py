"""Scientific meaning of contour colors, labels, and exported descriptions."""
from copy import deepcopy
import json
from sys import float_info
from math import nextafter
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


@pytest.mark.parametrize('levels', [
    [1., 1.000001, 1.000002],
    [1., nextafter(1., 2.),
     nextafter(nextafter(1., 2.), 2.)],
])
def test_close_tricontour_levels_have_distinct_numeric_labels(levels):
    payload = dict(x='x', y='y', columns=dict(x=[0, 1, 0], y=[0, 0, 1], z=[0, 2, 2]),
                   layout=dict(series_fields=['z'], triangles=[[0, 1, 2]], levels=levels))
    f, _ = figure('tricontour', payload)
    labels = [g.label for g in layout(f.spec.layers[0], f.data).glyphs]
    assert [float(label.split(' = ')[1]) for label in labels] == levels
    assert len(set(labels)) == len(levels)


@pytest.mark.parametrize('family', ['contour', 'contourf'])
def test_close_grid_scalar_labels_and_shared_band_boundaries(family):
    payload = dict(x='x', y='y', channels=dict(y2_field='z'),
                   columns=dict(x=[0, 1, 0, 1], y=[0, 0, 1, 1],
                                z=[1e6, 1e6+8e-6, 1e6, 1e6+8e-6]))
    f, _ = figure(family, payload)
    labels = [g.label for g in layout(f.spec.layers[0], f.data).glyphs]
    assert len(set(labels)) == (7 if family == 'contour' else 8)
    if family == 'contour':
        assert len({float(label.split(' = ')[1]) for label in labels}) == 7
    else:
        boundaries = [label.split('[', 1)[1][:-1].split(', ') for label in labels]
        assert all(float(low) < float(high) for low, high in boundaries)
        assert all(a[1] == b[0] for a, b in zip(boundaries, boundaries[1:]))
        assert float(boundaries[0][0]) == 1e6
        assert float(boundaries[-1][1]) == 1e6+8e-6
        assert all(label.endswith(')') for label in labels[:-1])
        assert labels[-1].endswith(']')


@pytest.mark.parametrize('level, expected', [(-0., 'z = -0'), (0., 'z = 0'),
                                            (1/3, 'z = 0.333333')])
def test_scalar_labels_preserve_signed_zero_and_ordinary_precision(level, expected):
    payload = dict(x='x', y='y', columns=dict(x=[0, 1, 0], y=[0, 0, 1], z=[-1, 2, 2]),
                   layout=dict(series_fields=['z'], triangles=[[0, 1, 2]], levels=[level]))
    f, _ = figure('tricontour', payload)
    glyph, = layout(f.spec.layers[0], f.data).glyphs
    assert glyph.label == expected


def test_scalar_number_precision_changes_only_colliding_values():
    from moxi._scalar import scalar_number_labels
    assert scalar_number_labels([-0., 0., 1., 1.000001, 1/3]) == [
        '-0', '0', '1', '1.000001', '0.333333']


@pytest.mark.parametrize('levels', [
    [2**60, 2**60+1, 2**60+2],
    [2**60-1, float(2**60), 2**60+1],
    [2**60+224, float(2**60+256), 2**60+257],
])
def test_colliding_integral_and_mixed_levels_keep_exact_numeric_labels(levels):
    from decimal import Decimal
    payload = dict(x='x', y='y', columns=dict(x=[0, 1, 0], y=[0, 0, 1],
                                             z=[0, 2**61, 2**61]),
                   layout=dict(series_fields=['z'], triangles=[[0, 1, 2]], levels=levels))
    f, _ = figure('tricontour', payload)
    glyphs = layout(f.spec.layers[0], f.data).glyphs
    labels = [g.label for g in glyphs]
    numbers = [Decimal(label.split(' = ')[1]) for label in labels]
    assert numbers == [Decimal(int(value)) for value in levels]
    assert len(set(numbers)) == len(levels)
    titles = [e.text for e in ET.fromstring(f.to_svg()).iter() if e.tag.endswith('}title')]
    assert titles == labels
    assert [row['label'] for row in f.accessibility() if row['role'] == 'glyph'] == labels


def test_adjacent_float_filled_band_label_includes_actual_maximum():
    high = nextafter(1., 2.)
    payload = dict(x='x', y='y', channels=dict(y2_field='z'),
                   columns=dict(x=[0, 1, 0, 1], y=[0, 0, 1, 1], z=[1., high, 1., high]))
    f, _ = figure('contourf', payload)
    glyph, = layout(f.spec.layers[0], f.data).glyphs
    assert glyph.part == 'band:4'
    assert glyph.label == f'z in [1, {high!r}]'
    titles = [e.text for e in ET.fromstring(f.to_svg()).iter() if e.tag.endswith('}title')]
    assert titles == [glyph.label]
    assert [row['label'] for row in f.accessibility() if row['role'] == 'glyph'] == [glyph.label]


@pytest.mark.parametrize('low,high', [
    (-1e15, .01), (-1e15, .1), (1., nextafter(1., 2.)),
])
def test_maximum_plateau_owns_one_closed_band_and_its_hit(low, high):
    payload = dict(x='x', y='y', channels=dict(y2_field='z'),
                   columns=dict(x=[0, 1, 2]*2, y=[0]*3 + [1]*3, z=[low, high, high]*2))
    f, _ = figure('contourf', payload)
    glyphs = layout(f.spec.layers[0], f.data).glyphs
    plateau, = [g for g in glyphs if g.row == 1]
    assert plateau.bounds == (1., 0., 2., 1.)
    assert plateau.label.endswith(f', {high!r}]')
    assert plateau.part == ('band:4' if low == 1. else 'band:7')
    assert list(plateau.source_rows) == [1, 2, 5, 4]
    titles = [e.text for e in ET.fromstring(f.to_svg()).iter() if e.tag.endswith('}title')]
    assert titles[-1] == plateau.label
    # Click the center of the right-hand cell in the default 640 × 480 view.
    hit = f.hit_test(468., 236., 1.)
    assert hit and hit['row_index'] == 1 and hit['source_rows'] == [1, 2, 5, 4]


def grid_figure(mark, z):
    width = len(z)//2
    columns = dict(x=list(range(width))*2, y=[0]*width+[1]*width, z=z)
    f, _ = figure(mark, dict(x='x', y='y', channels=dict(y2_field='z'), columns=columns))
    return f, layout(f.spec.layers[0], f.data).glyphs


@pytest.mark.parametrize('mirror', [False, True])
@pytest.mark.parametrize('base,span,last,area,band', [
    (2.**49, 8, 1, 307/392, 4),
    (-2.**49-1, 8, 1, 307/392, 4),
    (2.**49, 8, 0, 1/4, 3),  # Exact tie leaves the highs disconnected.
    (2.**49+.125, 4, 1, 59/72, 4),  # Other boundaries coincide.
    (2.**49, 4, 1, 59/72, 5),  # The interior cut itself repeats.
])
def test_translated_saddle_pairing_area_and_hit(mirror, base, span, last, area, band):
    offsets = [span, 0, last, span] if mirror else [0, span, span, last]
    z = [base + v/8 for v in offsets]
    _, lines = grid_figure('contour', z)
    # Traverse the preceding edge to the following edge of each isolated
    # corner. A strict high center isolates lows, a tie isolates highs.
    t = (span / 2) / (span - last)
    bottom, left = (.5, 0.), (0., .5 if not mirror else t)
    right, top = (1., .5 if mirror else t), (1-t if mirror else t, 1.)
    if mirror == bool(last):
        expected = [(bottom, right), (top, left)]
    else:
        expected = [(right, top), (left, bottom)]
    segments = [g.vertices for g in lines if g.part == 'level:4']
    assert len(segments) == 2
    for (start, end), (a, b) in zip(segments, expected):
        assert start == pytest.approx(a)
        assert end == pytest.approx(b)

    f, fills = grid_figure('contourf', z)
    above = [g.vertices for g in fills if int(g.part.split(':')[1]) >= 4]
    actual = sum(abs(sum(x*v-y*u for (x,y),(u,v) in zip(p,p[1:]+p[:1])))/2 for p in above)
    assert actual == pytest.approx(area)
    hit = f.hit_test(328., 236., 1.)
    assert hit['part'] == f'band:{band}' and hit['source_rows'] == [0, 1, 3, 2]
    assert hit['row_index'] == 0
    bounds = [base + span*i/64 for i in range(9)]
    entries = [r for r in f.accessibility() if r['role'] == 'glyph']
    titles = [e.text for e in ET.fromstring(f.to_svg()).iter() if e.tag.endswith('}title')]
    assert titles == [r['label'] for r in entries] == [g.label for g in fills]
    for g, entry in zip(fills, entries):
        k = int(g.part.split(':')[1])
        assert entry['part'] == g.part and entry['source_rows'] == [0, 1, 3, 2]
        assert g.label.startswith('z in [')
        assert list(map(float, g.label[6:-1].split(', '))) == bounds[k:k+2]
        assert g.label.endswith(']' if bounds[k+1] == bounds[-1] else ')')
    assert hit['label'] == next(g.label for g in fills if g.part == hit['part'])


def test_decimal_saddle_uses_the_represented_values():
    # The binary values of .1 and .9 sum to slightly more than one.
    f, _ = grid_figure('contourf', [.1, .9, .9, .1])
    assert f.hit_test(328., 236., 1.)['part'] == 'band:4'
    _, lines = grid_figure('contour', [.1, .9, .9, .1])
    assert [g.vertices for g in lines if g.part == 'level:4'] == [
        ((1., .5), (.5, 1.)), ((0., .5), (.5, 0.))]


@pytest.mark.parametrize('mirror', [False, True])
def test_adjacent_odd_lower_keeps_collapsed_lines_and_fill_hit(mirror):
    low = nextafter(1., 2.)
    high = nextafter(low, 2.)
    z = [high, low, low, high] if mirror else [low, high, high, low]
    # At the local minimum the legacy mean rounds up. Both lines collapse.
    f, lines = grid_figure('contour', z)
    assert not lines and f.hit_test(328., 236., 1.) is None
    fill, _ = grid_figure('contourf', z)
    assert fill.hit_test(328., 236., 1.)['part'] == 'band:3'


@pytest.mark.parametrize('mirror', [False, True])
@pytest.mark.parametrize('embedded', [False, True])
def test_adjacent_checkerboard_keeps_both_directed_lines_and_hit(mirror, embedded):
    if embedded:
        offsets = [3, 2, 0, 2, 3, 8] if mirror else [2, 3, 0, 3, 2, 8]
        z = [2.**49 + v/8 for v in offsets]
        rows, part, x, count = [0, 1, 4, 3], 'level:2', 188., 9
    else:
        high = nextafter(1., 2.)
        z = [high, 1., 1., high] if mirror else [1., high, high, 1.]
        rows, part, x, count = [0, 1, 3, 2], 'level:4', 328., 8
    f, lines = grid_figure('contour', z)
    diagonal = ((1, 0), (0, 1)) if mirror else ((0, 0), (1, 1))
    assert [g.vertices for g in lines if g.row == 0 and g.part == part] == [
        diagonal, diagonal[::-1]]
    entries = [r for r in f.accessibility() if r['role'] == 'glyph']
    titles = [e.text for e in ET.fromstring(f.to_svg()).iter() if e.tag.endswith('}title')]
    assert len(lines) == len(entries) == count
    assert titles == [r['label'] for r in entries] == [g.label for g in lines]
    assert sum(r['part'] == part and r['source_rows'] == rows for r in entries) == 2
    hit = f.hit_test(x, 236., 1.)
    assert hit['part'] == part and hit['source_rows'] == rows

    fill, bands = grid_figure('contourf', z)
    band = 'band:2' if embedded else 'band:4'
    assert [g.part for g in bands if g.row == 0] == [band, band]
    hit = fill.hit_test(x, 236., 1.)
    assert hit['part'] == band and hit['source_rows'] == rows
    assert hit['row_index'] == 0
    entries = [r for r in fill.accessibility() if r['role'] == 'glyph']
    titles = [e.text for e in ET.fromstring(fill.to_svg()).iter() if e.tag.endswith('}title')]
    assert titles == [r['label'] for r in entries] == [g.label for g in bands]
    for g in bands:
        if g.row == 0:
            assert hit['label'] == g.label
            assert g.label.startswith('z in [')
            assert list(map(float, g.label[6:-1].split(', '))) == sorted(z[:2])
            assert g.label.endswith(')' if embedded else ']')


def test_translated_non_saddle_keeps_endpoint_order():
    _, lines = grid_figure('contour', [2.**49 + v/8 for v in (0, 8, 1, 8)])
    line, = [g for g in lines if g.part == 'level:4']
    assert line.vertices == ((.5, 0.), (1-4/7, 1.))


@pytest.mark.parametrize('low,step,span', [
    (2.**49, .125, 8), (-1e15, .125, 8), (0., nextafter(0., 1.), 8),
    (2.**49, .125, 10),
])
def test_tight_band_colors_use_represented_boundaries(low, step, span):
    f, fills = grid_figure('contourf', [low, low+span*step]*2)
    bounds = range(9) if span == 8 else [0, 1, 2, 4, 5, 6, 8, 9, 10]
    expected = [.18+.80*(a+b)/(2*span) for a,b in zip(bounds, bounds[1:])]
    assert [g.color[0] for g in fills] == pytest.approx(expected)
    colors = {e.get('fill') for e in ET.fromstring(f.to_svg()).iter() if e.tag.endswith('}polygon')}
    assert len(colors) == 8
