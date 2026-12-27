"""Distribution shapes must not depend on the choice of data units or origin."""
import pytest

from moxi import PlotSpec, plot
from moxi.specialized import layout
from moxi.wave_b import WaveBMark


@pytest.mark.parametrize('mark', [WaveBMark.VIOLIN, WaveBMark.RIDGELINE])
@pytest.mark.parametrize('scale,shift', [(1., 1e14), (1e-170, 0.)])
def test_density_shape_is_invariant_to_units_and_origin(mark, scale, shift):
    values = [0.]*100 + [1.]*100 + [2.]*100
    spec = PlotSpec('Distribution units')
    layer = spec.add_catalog_mark(mark.value, 'density', 'group', 'value')
    spec.specialize(layer)

    def geometry(samples):
        f = plot(dict(group=['A']*len(samples), value=samples), spec)
        return layout(f.spec.layers[0], f.data).glyphs[0]

    baseline = geometry(values)
    transformed = geometry([scale*v+shift for v in values])
    # The density coordinate is independent of rounding along the value axis.
    density_axis = 0 if mark is WaveBMark.VIOLIN else 1
    assert [p[density_axis] for p in transformed.vertices] == pytest.approx(
        [p[density_axis] for p in baseline.vertices], rel=1e-12, abs=1e-12)
    assert transformed.source_rows == baseline.source_rows == tuple(range(len(values)))


@pytest.mark.parametrize('mark', [WaveBMark.VIOLIN, WaveBMark.RIDGELINE])
@pytest.mark.parametrize('lo,step', [(0., 5e-324), (1e15 - .125, .125), (1e14, .25)])
def test_density_preserves_screen_samples_and_picking_at_coarse_precision(mark, lo, step):
    spec = PlotSpec('Distribution samples')
    spec.specialize(spec.add_catalog_mark(mark.value, 'density', 'group', 'value'))

    def make(values):
        return plot(dict(group=['A'] * len(values), value=values), spec)

    expected = make([0., 1.] * 8)
    values = [lo, lo + step] * 8
    actual = make(values)
    raw = layout(actual.spec.layers[0], actual.data)
    axis = 1 if mark is WaveBMark.VIOLIN else 0
    samples = [p[axis] for p in raw.glyphs[0].vertices]
    assert (min(samples), max(samples)) == (lo, lo + step)
    assert [row['value'] for row in actual.table()] == values
    assert actual.to_svg() == expected.to_svg()
    left, top, width, height, *_ = expected._layout()
    # The two narrow peaks are separated by a low-density valley.
    for fraction in (.06, .5, .94):
        x, y = ((.6, fraction) if mark is WaveBMark.VIOLIN else (fraction, .5))
        point = left + width*x, top + height*y
        hit = expected.hit_test(*point, 0)
        assert (hit is None) == (fraction == .5)
        other = actual.hit_test(*point, 0)
        assert (other is None) == (hit is None)
        if hit is not None:
            assert other['source_rows'] == list(range(len(values)))


@pytest.mark.parametrize('mark', [WaveBMark.VIOLIN, WaveBMark.RIDGELINE])
def test_density_groups_share_one_value_axis_after_translation(mark):
    spec = PlotSpec('Grouped distributions')
    spec.specialize(spec.add_catalog_mark(mark.value, 'density', 'group', 'value'))
    groups = ['low', 'high', 'flat', 'low', 'high', 'low']
    offsets = [0., 6., 4., 2., 8., 1.]

    def svg(values):
        return plot(dict(group=groups, value=values), spec).to_svg()

    assert svg([-1e15 + v*.125 for v in offsets]) == svg(offsets)


@pytest.mark.parametrize('mark', [WaveBMark.VIOLIN, WaveBMark.RIDGELINE])
@pytest.mark.parametrize('size', [(240, 200), (640, 480), (1920, 1080)])
@pytest.mark.parametrize('unit,origin', [(.125, 1e15-512.), (.125, -1e15),
                                        (5e-324, 0.), (5e-324, -1e-320)])
@pytest.mark.parametrize('span,gap', [(1., 2400.), (30., 1000.), (64., 1000.)])
def test_density_preserves_narrow_groups_beside_distant_values(mark, size, unit, origin, span, gap):
    from math import isfinite

    spec = PlotSpec('Mixed density units')
    spec.specialize(spec.add_catalog_mark(mark.value, 'density', 'group', 'value'))
    groups = ['A']*16 + ['B']*16 + ['flat']*2
    offsets = [0., span]*8 + [gap, gap + span]*8 + [gap/2]*2

    def make(values):
        return plot(dict(group=groups, value=values), spec, width=size[0], height=size[1])

    reference = make(offsets)
    values = [origin + unit*v for v in offsets]
    actual = make(values)
    raw = layout(actual.spec.layers[0], actual.data)
    sources = [tuple(range(16)), tuple(range(16, 32)), (32, 33)]
    assert [g.source_rows for g in raw.glyphs] == sources
    assert [row['value'] for row in actual.table()] == values
    expected = [g.polygons[0] for _, g in reference._render_geometries()]
    rendered = [g.polygons[0] for _, g in actual._render_geometries()]
    assert len(expected) == len(rendered) == len(sources)
    value_axis = 1 if mark is WaveBMark.VIOLIN else 0
    for before, after in zip(expected, rendered):
        assert all(isfinite(c) for point in after for c in point)
        assert [c for point in after for c in point] == pytest.approx(
            [c for point in before for c in point], rel=1e-12, abs=1e-10)
    assert len({p[value_axis] for p in rendered[0]}) == 30
    assert actual.to_svg() == reference.to_svg()
    xs, ys = zip(*expected[0])
    for fraction in (.06, .5, .94):
        if mark is WaveBMark.VIOLIN:
            x, y = (min(xs)+3*max(xs))/4, min(ys)+(max(ys)-min(ys))*fraction
        else:
            x, y = min(xs)+(max(xs)-min(xs))*fraction, (min(ys)+max(ys))/2
        hit = reference.hit_test(x, y, 0)
        assert (hit is None) == (fraction == .5)
        other = actual.hit_test(x, y, 0)
        assert (other is None) == (hit is None)
        if hit is not None:
            assert other['source_rows'] == list(sources[0])

    if size == (640, 480) and span == 30:
        # Pixel centers near the outer curve changed owners even when
        # all 30 samples in the original units were distinct.
        x, y = (269.5, 47.5) if mark is WaveBMark.VIOLIN else (73.5, 28.5)
        expected_hit = reference.hit_test(x, y, 0)
        actual_hit = actual.hit_test(x, y, 0)
        assert (actual_hit is None) == (expected_hit is None)
        if expected_hit is not None:
            assert actual_hit['source_rows'] == expected_hit['source_rows']
