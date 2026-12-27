"""Only painted proportional cells can own their shared edge."""

import pytest

from moxi import PlotSpec, plot


@pytest.mark.parametrize("axis", ["width", "height"])
@pytest.mark.parametrize("mark", ["treemap", "marimekko"])
@pytest.mark.parametrize("weight", [1e-300, 1e-5])
def test_leading_cell_hit_uses_projected_area(axis, mark, weight):
    spec = PlotSpec("")
    if mark == "treemap":
        parent = "root" if axis == "width" else "branch"
        # Place parents after their children to separate source and tree order.
        rows = [("thin", parent, weight), ("bulk", parent, 1.), ("root", "", 0.)]
        if parent == "branch":
            rows.append(("branch", "root", 0.))
        columns = dict(zip(("id", "parent", "value"), map(list, zip(*rows))))
        layer = spec.add_catalog_mark(mark, x_field="id", y_field="value", y2_field="parent")
        spec.specialize(layer)
    else:
        columns = ({"category": ["thin", "bulk"], "a": [weight, 1.], "b": [0., 0.]}
                   if axis == "width" else {"category": ["row"], "a": [weight], "b": [1.]})
        layer = spec.add_catalog_mark(mark, x_field="category", y_field="a")
        spec.specialize(layer, series_fields=["a", "b"])
    figure = plot(columns, spec, width=640, height=480)
    thin, bulk = [geometry for _, geometry in figure._render_geometries()]
    left, top, right, bottom, _ = thin.rects[0]
    extent = right - left if axis == "width" else bottom - top
    collapsed = weight == 1e-300
    assert extent < .01 and (extent == 0) == collapsed
    owner = bulk if collapsed else thin
    for tolerance in (0, 8):
        hit = figure.hit_test((left + right) / 2, (top + bottom) / 2, tolerance=tolerance)
        assert hit["row_index"] == owner.source_row
        assert hit["source_rows"] == [owner.source_row]
        assert hit["part"] == owner.part
