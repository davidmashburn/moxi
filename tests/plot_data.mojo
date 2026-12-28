"""Stable-key plot data source contract test."""

from moxi import (
    selection_from_keys,
    test_check,
)
from std.collections import List
from moxi_plot import (
    COLUMN_BOOL,
    COLUMN_CATEGORY,
    COLUMN_FLOAT64,
    COLUMN_FLOAT32,
    COLUMN_INT64,
    COLUMN_STRING,
    PlotDataTable,
    column_kind_name,
)


def main() raises:
    var precise = PlotDataTable()
    var small = Float32(1.8143800820083272e-29)
    test_check(precise.append_with_key(7, small, -small))
    test_check(precise.add_float_column("weight"))
    test_check(precise.set_float_field("weight", 0, small))
    var encoded = precise.csv()
    var lines = encoded.split("\n")
    var cells = lines[1].split(",")
    test_check(Float32(Float64(cells[1])) == small)
    test_check(Float32(Float64(cells[2])) == -small)
    test_check(Float32(Float64(cells[3])) == small)

    var quoted = PlotDataTable()
    test_check(quoted.add_string_column('label,"quote"'))
    test_check(quoted.add_category_column("kind"))
    test_check(quoted.append_with_key(7, 1.0, 2.0))
    test_check(quoted.set_string_field('label,"quote"', 0, 'A, "quoted"\nline'))
    test_check(quoted.set_category_field("kind", 0, 'B"category'))
    test_check(quoted.csv() == 'key,x,y,"label,""quote""","kind"\n7,1.0,2.0,"A, ""quoted""\nline","B""category"\n')
    var bulk = PlotDataTable()
    test_check(bulk.add_float_column("extra"))
    var keys: List[Int] = [9, 2, 1000003, 0]
    var xs: List[Float32] = [1.0, 2.0, 3.0, 4.0]
    var ys: List[Float32] = [4.0, 3.0, 2.0, 1.0]
    var valid: List[Bool] = [True, False, True, True]
    test_check(bulk.append_rows(keys, xs, ys, valid, valid))
    test_check(bulk.key_at(1) == 2 and bulk.x_at(1) == 2.0)
    test_check(not bulk.row_is_valid(1))
    test_check(not bulk.field_is_valid("extra", 3))
    test_check(bulk.append(5.0, 6.0) == 1000004)
    var version = bulk.version
    keys = [10, 11, 12, 9]
    test_check(not bulk.append_rows(keys, xs, ys, valid, valid))
    test_check(bulk.version == version and bulk.row_count() == 5)
    keys = [10, 11, 12, 10]
    test_check(not bulk.append_rows(keys, xs, ys, valid, valid))
    keys = [10, 11, 12, -1]
    test_check(not bulk.append_rows(keys, xs, ys, valid, valid))
    keys = [10]
    test_check(not bulk.append_rows(keys, xs, ys, valid, valid))
    test_check(bulk.version == version and bulk.row_count() == 5)
    # A transient index reads current public storage, even after same-size edits.
    bulk.keys[0] = 77
    keys = [10, 11, 12, 77]
    test_check(not bulk.append_rows(keys, xs, ys, valid, valid))
    keys = [10, 11, 12, 9]
    test_check(bulk.append_rows(keys, xs, ys, valid, valid))
    var copied = bulk
    var cloned = bulk.clone()
    copied.rollover(1)
    test_check(copied.append_rows([77], [1.0], [2.0], [True], [True]))
    test_check(not cloned.append_rows([77], [1.0], [2.0], [True], [True]))
    var moved = copied^
    test_check(not moved.append_rows([77], [1.0], [2.0], [True], [True]))
    moved.replace(cloned)
    test_check(not moved.append_rows([10], [1.0], [2.0], [True], [True]))
    var exhausted_bulk = PlotDataTable()
    test_check(exhausted_bulk.append_rows([9223372036854775807, 1], [1.0, 2.0], [1.0, 2.0], [True, True], [True, True]))
    test_check(exhausted_bulk.append(0.0, 0.0) < 0)
    test_check(exhausted_bulk.append_rows([0], [1.0], [2.0], [True], [True]))
    test_check(not exhausted_bulk.append_rows([9223372036854775807], [1.0], [2.0], [True], [True]))
    var data = PlotDataTable()
    var first = data.append(0.0, 1.0)
    var second = data.append(1.0, 2.0)
    test_check(first == 0)
    test_check(second == 1)
    test_check(data.row_count() == 2)
    test_check(data.row_index(1) == 1)
    test_check(not data.append_with_key(1, 4.0, 5.0))
    test_check(data.patch_key(1, 3.0, 4.0))
    test_check(data.y_at(1) == 4.0)
    test_check(data.patch(0, 0.0, 0.0, True, False))
    test_check(not data.row_is_valid(0))
    test_check(data.csv().count_codepoints() > 10)
    _ = data.append(2.0, 3.0)
    _ = data.append(3.0, 4.0)
    data.rollover(2)
    test_check(data.row_count() == 2)
    test_check(data.key_at(0) == 2)
    test_check(data.version >= 7)

    # Generated keys stay beyond sparse explicit keys, including after
    # rollover, and failed duplicate inserts do not consume a generated key.
    var sparse = PlotDataTable()
    test_check(sparse.add_float_column("extra"))
    test_check(sparse.append_with_key(1000, 1.0, 2.0))
    test_check(sparse.append_with_key(12, 3.0, 4.0))
    var sparse_version = sparse.version
    test_check(not sparse.append_with_key(1000, 9.0, 9.0))
    test_check(sparse.version == sparse_version)
    test_check(sparse.append(5.0, 6.0) == 1001)
    test_check(sparse.version == sparse_version + 1)
    test_check(not sparse.field_is_valid("extra", 2))
    sparse.rollover(1)
    test_check(sparse.append(7.0, 8.0) == 1002)
    test_check(sparse.key_at(0) == 1001)
    test_check(sparse.key_at(1) == 1002)

    var maximum_key = PlotDataTable()
    test_check(maximum_key.append_with_key(9223372036854775807, 1.0, 2.0))
    test_check(not maximum_key.append_with_key(9223372036854775807, 3.0, 4.0))
    test_check(maximum_key.row_count() == 1)
    test_check(maximum_key.append_with_key(7, 5.0, 6.0))
    test_check(not maximum_key.append_with_key(9223372036854775807, 7.0, 8.0))
    test_check(maximum_key.append(9.0, 10.0) < 0)
    test_check(maximum_key.row_count() == 2)

    var typed = PlotDataTable()
    test_check(typed.add_float_column("temperature"))
    test_check(typed.add_int_column("timestamp"))
    test_check(typed.add_bool_column("enabled"))
    test_check(typed.add_string_column("region"))
    test_check(typed.add_float64_column("precise"))
    test_check(typed.add_category_column("kind"))
    test_check(typed.append_with_key(41, 2.0, 3.0))
    test_check(typed.append_with_key(42, 4.0, 5.0))
    test_check(typed.set_float_field("temperature", 0, 20.5))
    test_check(typed.set_int_field("timestamp", 0, 1700000000))
    test_check(typed.set_bool_field("enabled", 0, True))
    test_check(typed.set_string_field("region", 0, "west"))
    test_check(typed.set_float64_field("precise", 0, 20.75))
    test_check(typed.set_category_field("kind", 0, "primary"))
    test_check(typed.field_kind("temperature") == COLUMN_FLOAT32)
    test_check(typed.field_kind("timestamp") == COLUMN_INT64)
    test_check(typed.field_kind("region") == COLUMN_STRING)
    test_check(typed.field_kind("precise") == COLUMN_FLOAT64)
    test_check(typed.field_kind("kind") == COLUMN_CATEGORY)
    test_check(column_kind_name(COLUMN_BOOL) == "bool")
    test_check(typed.float_field_at("temperature", 0) == 20.5)
    test_check(typed.int_field_at("timestamp", 0) == 1700000000)
    test_check(typed.bool_field_at("enabled", 0))
    test_check(typed.string_field_at("region", 0) == "west")
    test_check(typed.float_field_at("precise", 0) > 20.5)
    test_check(typed.string_field_at("kind", 0) == "primary")
    test_check(typed.row_is_valid_fields("temperature", "y", 0))
    var frozen = typed.snapshot()
    test_check(typed.patch_key(41, 9.0, 10.0))
    test_check(frozen.float_at("x", 0) == 2.0)
    var view = typed.view(0, 2)
    test_check(view.row_count() == 2)
    test_check(view.key_at(1) == 42)
    test_check(view.float_at("temperature", 0) == 20.5)
    var calculated = typed.calculate_constant("baseline", 3.5)
    test_check(calculated.field_is_valid("baseline", 1))
    test_check(calculated.float_field_at("baseline", 1) == 3.5)
    test_check(typed.set_float_field("temperature", 1, 4.0))
    test_check(typed.set_string_field("region", 1, "east"))
    var binned = calculated.bin_field("temperature", "temperature_bin", 5.0)
    test_check(binned.float_field_at("temperature_bin", 0) == 20.0)
    var rolling = typed.rolling_mean("temperature", "temperature_mean", 2)
    test_check(rolling.float_field_at("temperature_mean", 1) == 12.25)
    var grouped = typed.aggregate("region", "temperature", "total")
    test_check(grouped.row_count() == 2)
    test_check(grouped.float_field_at("total", 0) == 20.5)
    var counts = typed.aggregate("region", "", "count")
    test_check(counts.row_count() == 2)
    test_check(counts.y_at(0) == 1.0)
    var sampled = typed.sample_rows(1)
    test_check(sampled.row_count() == 1)
    test_check(sampled.key_at(0) == 41)
    var stacked = typed.stack("x", "running")
    test_check(stacked.float_field_at("running", 1) == 13.0)
    var imputed = typed.patch(1, 0.0, 0.0, False, True)
    test_check(imputed)
    var filled = typed.impute("x", 8.0)
    test_check(filled.x_at(1) == 8.0)
    var replacement = PlotDataTable()
    _ = replacement.add_string_column("region")
    _ = replacement.append_with_key(99, 7.0, 8.0)
    _ = replacement.set_string_field("region", 0, "central")
    typed.replace(replacement)
    test_check(typed.key_at(0) == 99)
    test_check(typed.string_field_at("region", 0) == "central")
    test_check(replacement.key_at(0) == 99)
    var selected_view = typed.view_selection(selection_from_keys([99]))
    test_check(selected_view.row_count() == 1)
    test_check(selected_view.key_at(0) == 99)
    print("Moxi plot-data test passed")
