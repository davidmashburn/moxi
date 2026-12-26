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
