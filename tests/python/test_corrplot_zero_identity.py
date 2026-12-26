"""Zero corrplot cells retain source rows without becoming hit targets."""
from moxi import PlotSpec, plot


def _figure(columns, fields):
    spec = PlotSpec()
    layer = spec.add_catalog_mark("corrplot", x_field="label", y_field=fields[0])
    spec.specialize(layer, series_fields=fields)
    return plot(columns, spec)


def _center(figure, row, column):
    left, top, width, height, *_ = figure._layout()
    count = figure.data.row_count
    return left + (column + .5) * width / count, top + (row + .5) * height / count


def test_zero_corrplot_cell_is_invisible_and_not_a_hit_target():
    figure = _figure({"label": ["only"], "value": [0]}, ["value"])
    x, y = _center(figure, 0, 0)
    rgba = figure.to_rgba()
    offset = 4 * (round(y) * figure.width + round(x))
    assert rgba[offset:offset + 4] == bytes((255, 255, 255, 255))
    assert figure.table()[0]["value"] == 0
    assert figure.hit_test(x, y, tolerance=0) is None


def test_corrplot_zero_cells_keep_identity_after_row_and_series_reorder():
    original = {"label": ["A", "B"], "a": [1, 0], "b": [0, -1],
                "record_id": ["first", "second"], "optional_note": [None, "note"]}
    for order in ((0, 1), (1, 0)):
        columns = {key: [values[i] for i in order] for key, values in original.items()}
        for fields in (["a", "b"], ["b", "a"]):
            figure = _figure(columns, fields)
            for row, source in enumerate(figure.table()):
                assert source["record_id"] == columns["record_id"][row]
                assert source["optional_note"] == columns["optional_note"][row]
                for column, field in enumerate(fields):
                    hit = figure.hit_test(*_center(figure, row, column), tolerance=0)
                    if columns[field][row] == 0:
                        assert hit is None
                    else:
                        assert (hit["row_index"], hit["part"], hit["source_rows"]) == (
                            row, "cell:" + field, [row],
                        )
