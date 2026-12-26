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
