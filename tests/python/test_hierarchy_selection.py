"""Visible tree nodes own selection over their incident edges."""
import math
import unittest
from xml.etree import ElementTree as ET
from moxi import PlotSpec, plot


class TreeNodeSelectionTests(unittest.TestCase):
    def test_transparent_tree_does_not_claim_nodes_or_edges(self):
        spec = PlotSpec('Tree opacity')
        layer = spec.add_catalog_mark('tree', x_field='id', y_field='value', y2_field='parent')
        spec.specialize(layer)
        spec.add_click_select()
        f = plot({'id': ['root', 'leaf'], 'parent': ['', 'root'], 'value': [0, 1]}, spec)
        circles = ET.fromstring(f.to_svg()).findall(".//{*}circle[@data-mark='tree']")
        root, leaf = ((float(c.get('cx')), float(c.get('cy'))) for c in circles)
        x, y = root
        for opacity in (0.0, 0.25):
            spec.layers[0].opacity = opacity
            for point, part in ((root, 'node'), ((x+1, y+1), 'node'),
                                ((x, (y+leaf[1])/2), 'parent-edge')):
                hit = f.hit_test(*point, tolerance=0)
                if opacity == 0:
                    self.assertIsNone(hit)
                else:
                    self.assertEqual(hit['part'], part)

    def test_visible_nodes_own_selection_after_source_reorder(self):
        cases = (
            (('root', 'left', 'right'), ('root', 'left', 'right')),
            (('left', 'root', 'right'), ('root', 'left', 'right')),
            (('right', 'left', 'root'), ('root', 'right', 'left')),
        )
        for order, draw_order in cases:
            with self.subTest(order=order):
                spec = PlotSpec('Tree node selection')
                layer = spec.add_catalog_mark('tree', x_field='id', y_field='value', y2_field='parent')
                spec.specialize(layer)
                spec.add_click_select()
                f = plot({'id': list(order),
                          'parent': ['' if name == 'root' else 'root' for name in order],
                          'value': [0 if name == 'root' else 1 for name in order]}, spec)
                svg = ET.fromstring(f.to_svg())
                circles = svg.findall(".//{*}circle[@data-mark='tree']")
                edges = svg.findall(".//{*}line[@data-mark='tree']")
                self.assertEqual((len(circles), len(edges)), (3, 2))
                for circle, name in zip(circles, draw_order):
                    x, y = float(circle.get('cx')), float(circle.get('cy'))
                    # Move one pixel along an incident edge, inside the radius-3 node.
                    target = circles[1] if name == 'root' else circles[0]
                    dx, dy = float(target.get('cx')) - x, float(target.get('cy')) - y
                    length = math.hypot(dx, dy)
                    x, y = x + dx / length, y + dy / length
                    expected_row = order.index(name)
                    for tolerance in (0, 8):
                        hit = f.hit_test(x, y, tolerance=tolerance)
                        self.assertIsNotNone(hit)
                        self.assertEqual(
                            (hit['row_index'], hit['source_rows'], hit['part']),
                            (expected_row, [expected_row], 'node'))
                # Mid-edge selections retain both endpoint source rows.
                for edge, name in zip(edges, draw_order[1:]):
                    x = (float(edge.get('x1')) + float(edge.get('x2'))) / 2
                    y = (float(edge.get('y1')) + float(edge.get('y2'))) / 2
                    hit = f.hit_test(x, y)
                    self.assertEqual(
                        (hit['row_index'], hit['source_rows'], hit['part']),
                        (order.index(name), [order.index('root'), order.index(name)], 'parent-edge'))


if __name__ == '__main__':
    unittest.main(verbosity=2)
