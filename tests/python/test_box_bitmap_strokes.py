"""Box summary hairlines remain continuous and one pixel thick in bitmap exports."""

import math
import struct
import unittest
import zlib

from moxi import PlotSpec, plot


_DARK = bytes((36, 50, 74, 255))


def _figure(values, groups=None, *, size=(320, 240), color=(.4, .85, .55, .9), opacity=1.):
    spec = PlotSpec("")
    spec.add_box("", "value", "group" if groups is not None else "", color=color)
    spec.layers[0].opacity = opacity
    data = {"value": values}
    if groups is not None:
        data["group"] = groups
    return plot(data, spec, width=size[0], height=size[1])


def _pixel(rgba, width, x, y):
    offset = 4 * (y * width + x)
    return rgba[offset:offset + 4]


def _png_rgba(png):
    # Read the exported PNG independently of Moxi's RGBA export method.
    offset, image, header = 8, bytearray(), None
    assert png[:8] == b"\x89PNG\r\n\x1a\n"
    while offset < len(png):
        length, = struct.unpack_from("!I", png, offset)
        kind = png[offset + 4:offset + 8]
        data = png[offset + 8:offset + 8 + length]
        if kind == b"IHDR":
            header = struct.unpack("!IIBBBBB", data)
        elif kind == b"IDAT":
            image.extend(data)
        offset += length + 12
    width, height, depth, color_type, compression, filtering, interlace = header
    assert (depth, color_type, compression, filtering, interlace) == (8, 6, 0, 0, 0)
    decoded = zlib.decompress(image)
    stride = 4 * width + 1
    assert len(decoded) == stride * height
    assert all(decoded[y * stride] == 0 for y in range(height))
    return b"".join(decoded[y * stride + 1:(y + 1) * stride] for y in range(height))


class BoxBitmapStrokeTests(unittest.TestCase):
    def assert_hairlines(self, figure, rgba=None):
        rgba = figure.to_rgba() if rgba is None else rgba
        boxes = [box for _, geometry in figure._render_geometries() for box in geometry.boxes]
        for box in boxes:
            x0, x1, q1, q3, low, high, median = box
            # Inspect multiple cross-sections, away from the intersecting whisker.
            for fraction in (.2, .35, .65, .8):
                x = math.floor(x0 + fraction * (x1 - x0))
                y = math.floor(median)
                cross = [_pixel(rgba, figure.width, x, py)
                         for py in range(y - 2, y + 3)]
                self.assertEqual(cross.count(_DARK), 1, (box, x, cross))
            center = math.floor((x0 + x1) / 2)
            for start, end in ((low, q1), (q3, high)):
                if abs(end - start) < 8:
                    continue
                for fraction in (.25, .5, .75):
                    y = math.floor(start + fraction * (end - start))
                    cross = [_pixel(rgba, figure.width, px, y)
                             for px in range(center - 2, center + 3)]
                    self.assertEqual(cross.count(_DARK), 1, (box, y, cross))

    def test_even_size_integer_aligned_strokes(self):
        self.assert_hairlines(_figure([0, 1, 2, 3, 4]))

    def test_integer_alignment_does_not_double_stroke_thickness(self):
        self.assert_hairlines(_figure([0, 1, 2, 3, 4], size=(318, 240)))

    def test_dimension_parities_and_fractional_value_alignment(self):
        for width in (319, 320, 321, 322):
            for height in (239, 240, 241, 242):
                for values in ([0, 1, 2, 3, 4], [-11, 0, 1, 2, 39]):
                    with self.subTest(size=(width, height), values=values):
                        self.assert_hairlines(_figure(values, size=(width, height)))

    def test_grouped_summaries_and_collapsed_bodies(self):
        for values, groups in (([0, 1, 2, 3, 4] * 3, ["A"] * 5 + ["B"] * 5 + ["C"] * 5),
                               ([5], None), ([5] * 5, None)):
            with self.subTest(values=values, groups=groups):
                self.assert_hairlines(_figure(values, groups))

    def test_strokes_stay_opaque_when_fill_changes(self):
        for color, opacity in (((1., 1., 1., 1.), 1.), ((1., 0., 0., 0.), 1.),
                               ((1., 0., 0., 1.), 0.), ((.8, .2, .1, .6), .5)):
            with self.subTest(color=color, opacity=opacity):
                figure = _figure([0, 1, 2, 3, 4], color=color, opacity=opacity)
                figure.spec.layers[0].line_width = 7.
                self.assert_hairlines(figure)

    def test_png_carries_visible_single_pixel_strokes(self):
        figure = _figure([0, 1, 2, 3, 4])
        rgba = _png_rgba(figure.to_png())
        self.assertEqual(rgba, figure.to_rgba())
        self.assert_hairlines(figure, rgba)

    def test_empty_and_nonfinite_values_add_no_strokes(self):
        for values in ([], [None, "bad", float("nan"), float("inf")]):
            with self.subTest(values=values):
                figure = _figure(values)
                self.assertFalse(any(geometry.boxes for _, geometry in figure._render_geometries()))
                rgba = figure.to_rgba()
                self.assertFalse(any(rgba[offset:offset + 4] == _DARK
                                     for offset in range(0, len(rgba), 4)))


if __name__ == "__main__":
    unittest.main()
