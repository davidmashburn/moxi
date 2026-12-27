"""Line paths apply opacity once per stroke in the software renderer."""

import pytest

from moxi import PlotSpec, plot


@pytest.mark.parametrize("width", [.5, 1., 3., 9.])
@pytest.mark.parametrize("copies", [1, 2])
@pytest.mark.parametrize("ys", [[1, 3, 1, 3], [1, 3, 2, 1]])
def test_translucent_line_covers_each_pixel_once_per_layer(width, copies, ys):
    spec = PlotSpec("")
    for _ in range(copies):
        spec.add_line(color=(1., 0., 0., .4))
        spec.layers[-1].opacity = .5
        spec.layers[-1].line_width = width
    # The first path retraces the same segment. The second crosses itself.
    figure = plot(dict(x=[1, 3, 1, 3], y=ys), spec, width=210, height=170)
    rgba = figure.to_rgba()
    # Compare the full path footprint on white, including caps and joins, against an opaque run.
    opaque_spec = PlotSpec("")
    opaque_spec.add_line(color=(1., 0., 0., 1.))
    opaque_spec.layers[0].line_width = width
    opaque = plot(dict(x=[1, 3, 1, 3], y=ys), opaque_spec, width=210, height=170).to_rgba()
    red = bytes((255, 0, 0, 255))
    shade = 204 if copies == 1 else 163
    mask = [i for i in range(0, len(opaque), 4) if opaque[i:i+4] == red]
    assert len(mask) > 20
    assert {rgba[i:i+4] for i in mask} == {bytes((255, shade, shade, 255))}


@pytest.mark.parametrize("opacity", [0., .5, 1.])
def test_single_observation_matches_the_scatter_marker(opacity):
    def chart(mark):
        spec = PlotSpec("")
        spec.add_layer(mark, color=(1., 0., 0., 1.))
        spec.layers[0].opacity = opacity
        spec.layers[0].size = 13.
        figure = plot(dict(x=[1], y=[2]), spec, width=210, height=170)
        x, y = figure._points(spec.layers[0])[0]
        hit = figure.hit_test(x, y)
        if opacity:
            assert hit["row_index"] == 0
        else:
            assert hit is None
        return figure.to_rgba(), figure.to_png()

    assert chart("line") == chart("scatter")
