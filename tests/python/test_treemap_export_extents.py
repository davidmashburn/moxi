"""Treemap exports preserve proportional leaf areas and source identities."""
import math
import re
import unittest
from xml.etree import ElementTree as ET

from moxi import PlotSpec, plot


def _figure(axis, reverse=False):
    records = [('root', '', 0.), ('bulk', 'root', 100000.), ('thin', 'root', 1.), ('zero', 'root', 0.)]
    if axis == 'height':
        records = [('root', '', 0.), ('branch', 'root', 0.), ('bulk', 'branch', 100000.), ('thin', 'branch', 1.), ('zero', 'branch', 0.)]
    if reverse:
        records.reverse()
    spec = PlotSpec('')
    layer = spec.add_catalog_mark('treemap', x_field='id', y_field='value', y2_field='parent')
    spec.specialize(layer)
    columns = {key: [row[i] for row in records] for i, key in enumerate(('id', 'parent', 'value'))}
    return plot(columns, spec, width=640, height=480)


def _check_extent(axis, format):
    figure = _figure(axis)
    geometry = list(figure._render_geometries())[-1][1]
    left, top, right, bottom, _ = geometry.rects[0]
    expected = right - left if axis == 'width' else bottom - top
    assert 0 < expected < .01
    if format == 'svg':
        leaves = ET.fromstring(figure.to_svg()).findall('.//{*}rect[@data-mark="treemap"]')
        observed = float(leaves[-1].get(axis))
    else:
        rectangles = re.findall(rb' rg ([-+0-9.e]+) ([-+0-9.e]+) ([-+0-9.e]+) ([-+0-9.e]+) re f', figure.to_pdf())[1:]
        observed = float(rectangles[-1][2 if axis == 'width' else 3])
    assert math.isclose(observed, expected, rel_tol=2e-5, abs_tol=1e-8), (observed, expected)


def _check_identity(reverse):
    figure = _figure('height', reverse)
    table = figure.table()
    assert [r['object_id'] for r in table] == figure.data.column('id')
    assert [r['row_index'] for r in figure.accessibility() if r['role'] == 'row'] == list(range(len(table)))
    for _, geometry in figure._render_geometries():
        x0, y0, x1, y1, _ = geometry.rects[0]
        hit = figure.hit_test((x0+x1)/2, (y0+y1)/2, tolerance=0)
        assert hit['row_index'] == geometry.source_row
        assert hit['source_rows'] == [geometry.source_row]
        assert table[geometry.source_row]['id'] in ('bulk', 'thin')


def _check_collapsed(axis):
    spec = _figure(axis).spec
    ids = ['root']
    parents = ['']
    if axis == 'height':
        ids.append('branch')
        parents.append('root')
    columns = {'id': ids + ['one', 'two', 'three', 'thin'],
               'parent': parents + [ids[-1]] * 4,
               'value': [0.] * len(ids) + [1., 4., 1., 1e-300]}
    figure = plot(columns, spec, width=640, height=480)
    control = plot(dict(columns, value=columns['value'][:-1] + [0.]), spec, width=640, height=480)
    thin = list(figure._render_geometries())[-1][1]
    dimension = 0 if axis == 'width' else 1
    assert thin.rects[0][dimension] == thin.rects[0][dimension + 2]
    row = len(ids) + 3
    assert thin.source_row == row and thin.source_rows == (row,)
    assert len(figure.table()) == len(control.table()) == row + 1
    location = (621.5, 234.5) if axis == 'width' else (338., 449.5)
    assert figure.hit_test(*location, tolerance=0)['row_index'] == row - 1
    assert figure.to_rgba() == control.to_rgba()
    assert figure.to_png() == control.to_png()
    assert figure.to_pdf() == control.to_pdf()


class TreemapExportExtentsTest(unittest.TestCase):
    def test_subpixel_leaf_extents(self):
        for axis in ('width', 'height'):
            for format in ('svg', 'pdf'):
                with self.subTest(axis=axis, format=format):
                    _check_extent(axis, format)

    def test_reordered_source_identity(self):
        for reverse in (False, True):
            with self.subTest(reverse=reverse):
                _check_identity(reverse)

    def test_collapsed_leaf_does_not_paint(self):
        for axis in ('width', 'height'):
            with self.subTest(axis=axis):
                _check_collapsed(axis)


if __name__ == '__main__':
    unittest.main()
