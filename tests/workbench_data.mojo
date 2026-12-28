"""App-local numerical workbench data and CSV contract tests."""

from std.collections import List

from moxi import test_check
from moxi_demo.workbench_data import (
    WorkbenchData,
    make_workbench_fixture,
)


def _csv_with_rows(row_count: Int) -> String:
    var lines = List[String](capacity=row_count + 1)
    lines.append("value")
    for row in range(row_count):
        lines.append(String(row))
    return "\n".join(lines)


def _wide_header(column_count: Int) -> String:
    var fields = List[String](capacity=column_count)
    for column in range(column_count):
        fields.append(String("field", column))
    return ",".join(fields)


def _oversized_csv() -> String:
    # Build just over the byte cap from reusable chunks so this test does not
    # append one codepoint at a time.  The loader must reject before parsing.
    var zeroes = List[String](capacity=1024)
    for _ in range(1024):
        zeroes.append("0")
    var chunk = "".join(zeroes)
    var chunks = List[String](capacity=32769)
    chunks.append("value\n")
    for _ in range(32768):
        chunks.append(chunk)
    return "".join(chunks)


def _check_selection_counts(data: WorkbenchData, expected_visible: Int, expected_hidden: Int):
    var visible = 0
    for row in range(data.visible_count()):
        visible += Int(data.is_selected_key(data.visible_key_at(row)))
    test_check(visible == expected_visible)
    test_check(data.selected_visible_count() == visible)
    test_check(data.hidden_selected_count() == data.selected_count() - visible)
    test_check(data.hidden_selected_count() == expected_hidden)


def _check_selection_projections():
    var data = WorkbenchData()
    test_check(data.load_csv(_csv_with_rows(100)).accepted)
    _check_selection_counts(data, 0, 0)
    test_check(data.select_key(99))
    test_check(data.select_key(0))
    test_check(data.sort_visible("value", True))
    _check_selection_counts(data, 2, 0)
    test_check(data.set_filter("value", -1.0))
    _check_selection_counts(data, 2, 0)
    data.set_threshold(0)
    _check_selection_counts(data, 1, 1)
    data.set_threshold(97)
    _check_selection_counts(data, 1, 1)
    data.set_threshold(100)
    _check_selection_counts(data, 0, 2)
    data.clear_filter()
    _check_selection_counts(data, 2, 0)
    test_check(data.selected.add(1000))
    _check_selection_counts(data, 2, 1)

    test_check(data.load_csv("key,value\n45,7\n12,9\n").accepted)
    _check_selection_counts(data, 0, 0)
    test_check(not data.select_key(99))
    test_check(data.select_key(12))
    _check_selection_counts(data, 1, 0)
    test_check(data.set_filter("value", 8.0))
    _check_selection_counts(data, 1, 0)
    test_check(not data.load_csv("value\ninvalid\n").accepted)
    _check_selection_counts(data, 1, 0)


def _check_sorted_filter_edits():
    var data = WorkbenchData()
    test_check(data.load_csv(
        "key,value,other,rank\n10,2,8,3\n11,4,,3\n12,,9,5\n13,4,2,\n14,6,7,3\n"
    ).accepted)
    test_check(data.sort_visible("rank", True))
    test_check(data.select_key(11))
    test_check(data.select_key(12))
    test_check(data.set_filter("value", 3.0))
    # Equal ranks keep source order. The missing rank sorts last.
    test_check(data.visible_count() == 3)
    test_check(data.visible_key_at(0) == 11)
    test_check(data.visible_key_at(1) == 14)
    test_check(data.visible_key_at(2) == 13)
    _check_selection_counts(data, 1, 1)
    test_check(data.set_filter("value", 4.0))
    test_check(data.visible_count() == 1 and data.visible_key_at(0) == 14)
    _check_selection_counts(data, 0, 2)

    test_check(data.set_filter("other", 7.0))
    test_check(not data.set_filter("missing", -1.0))
    test_check(data.filter_is_active() and data.selected_field() == "other")
    test_check(data.filter_threshold == 7.0)
    test_check(data.visible_count() == 2)
    test_check(data.visible_key_at(0) == 12 and data.visible_key_at(1) == 10)
    _check_selection_counts(data, 1, 1)


def main() raises:
    var small = WorkbenchData()
    test_check(small.load_csv("key,a,b\n7,1.8143800820083272e-29,-1.8143800820083272e-29\n").accepted)
    test_check(small.select_key(7))
    var copy_small = WorkbenchData()
    test_check(copy_small.load_csv(small.export_selected_csv()).accepted)
    for name in ["a", "b"]:
        test_check(copy_small.value_at(name, 0) == small.value_at(name, 0))

    _check_sorted_filter_edits()
    _check_selection_projections()
    var fixture = make_workbench_fixture()
    test_check(fixture.row_count() == 48)
    test_check(fixture.field_count() == 5)
    test_check(fixture.field_name(0) == "x")
    test_check(fixture.field_name(1) == "y")
    test_check(fixture.field_name(2) == "time")
    test_check(fixture.field_name(3) == "value")
    test_check(fixture.field_name(4) == "size")
    test_check(fixture.visible_count() == 48)
    test_check(fixture.key_at(0) == 0)
    test_check(fixture.key_at(47) == 47)
    test_check(fixture.value_is_valid("value", 0))
    test_check(fixture.value_at("value", 0) == 1.0)
    test_check(not fixture.value_is_valid("unknown", 0))
    test_check(fixture.value_at("unknown", 0) == 0.0)

    var first_key = fixture.key_at(0)
    test_check(fixture.select_key(first_key))
    test_check(fixture.is_selected_key(first_key))
    test_check(fixture.selected_count() == 1)
    test_check(fixture.set_filter("value", 6.0))
    test_check(fixture.visible_count() > 0)
    test_check(fixture.visible_count() < fixture.row_count())
    test_check(fixture.selection_contains_hidden())
    test_check(fixture.hidden_selected_count() == 1)
    test_check(fixture.selected_visible_count() == 0)
    test_check(fixture.sort_visible("value", True))
    test_check(fixture.visible_value_at("value", 0) >= fixture.visible_value_at("value", 1))
    fixture.clear_filter()
    test_check(fixture.visible_count() == fixture.row_count())
    test_check(fixture.selected_count() == 1)
    fixture.clear_sort()

    var exported = fixture.export_selected_csv()
    test_check(exported == "key,x,y,time,value,size\n0,0.0,1.0,1700000000.0,1.0,4.0\n")

    var imported = WorkbenchData()
    var loaded = imported.load_csv("key,a,b\n7,1.5,\n11,null,-2\n")
    test_check(loaded.accepted)
    test_check(loaded.rows == 2)
    test_check(loaded.columns == 2)
    test_check(loaded.missing_values == 2)
    test_check(imported.row_count() == 2)
    test_check(imported.key_at(0) == 7)
    test_check(imported.key_at(1) == 11)
    test_check(imported.value_is_valid("a", 0))
    test_check(not imported.value_is_valid("b", 0))
    test_check(imported.value_is_valid("b", 1))
    test_check(imported.value_at("b", 1) == -2.0)
    test_check(imported.select_key(11))
    test_check(imported.export_selected_csv() == "key,a,b\n11,,-2.0\n")

    var stable = WorkbenchData()
    var stable_result = stable.load_csv(
        "key,value\n10,2\n11,1\n12,2\n13,\n"
    )
    test_check(stable_result.accepted)
    test_check(stable.sort_visible("value"))
    test_check(stable.visible_key_at(0) == 11)
    test_check(stable.visible_key_at(1) == 10)
    test_check(stable.visible_key_at(2) == 12)
    test_check(stable.visible_key_at(3) == 13)
    test_check(stable.sort_visible("value", True))
    test_check(stable.visible_key_at(0) == 10)
    test_check(stable.visible_key_at(1) == 12)
    test_check(stable.visible_key_at(2) == 11)
    test_check(stable.visible_key_at(3) == 13)

    # Float32 values must survive selected CSV export and re-import exactly,
    # including scientific notation and the finite range boundaries.
    var roundtrip = WorkbenchData()
    var roundtrip_result = roundtrip.load_csv(
        "key,value\n"
        "7,0.00000123456789\n"
        "8,3.4028234e38\n"
        "9,-3.4028234e38\n"
        "10,1.1754944e-38\n"
        "11,1e-40\n"
        "12,1.4012985e-45\n"
        "13,-1.4012985e-45\n"
    )
    test_check(roundtrip_result.accepted)
    test_check(roundtrip.value_at("value", 4) != 0.0)
    test_check(roundtrip.value_at("value", 5) != 0.0)
    test_check(roundtrip.value_at("value", 6) != 0.0)
    for row in range(roundtrip.row_count()):
        test_check(roundtrip.select_key(roundtrip.key_at(row)))
    var roundtrip_export = roundtrip.export_selected_csv()
    var roundtrip_copy = WorkbenchData()
    var roundtrip_copy_result = roundtrip_copy.load_csv(roundtrip_export)
    test_check(roundtrip_copy_result.accepted)
    for row in range(roundtrip.row_count()):
        test_check(
            roundtrip.value_at("value", row)
            == roundtrip_copy.value_at("value", row)
        )
    var overflow = roundtrip_copy.load_csv("value\n3.5e38\n")
    test_check(not overflow.accepted)
    test_check(roundtrip_copy.row_count() == roundtrip.row_count())

    # The tie at the overflow midpoint rounds to infinity, for either sign.
    for sign in [String(""), String("-")]:
        var preserved = WorkbenchData()
        test_check(preserved.load_csv("key,value\n73,1\n").accepted)
        test_check(preserved.select_key(73))
        for spelling in [
            String("34028235677973366163753939545814256844800e-2"),
            String("3.40282356779733661637539395458142568448e38"),
            String(".000340282356779733661637539395458142568448E+42"),
            String("340282356779733661637539395458142568448.01"),
        ]:
            var midpoint = preserved.load_csv(String("key,value\n1,2\n2,", sign, spelling, "\n"))
            test_check(not midpoint.accepted)
            test_check(preserved.row_count() == 1)
            test_check(preserved.is_selected_key(73))
            test_check(preserved.value_at("value", 0) == 1.0)
        var near = preserved.load_csv(
            String(
                "value\n", sign, "3.4028235e38\n",
                sign, "340282356779733661637539395458142568447.999\n",
            )
        )
        test_check(near.accepted)
        test_check(preserved.value_at("value", 0) == preserved.value_at("value", 1))

    var wide = WorkbenchData()
    var wide_result = wide.load_csv(_wide_header(65))
    test_check(not wide_result.accepted)
    test_check(wide_result.columns == 65)

    var oversized = WorkbenchData()
    var oversized_result = oversized.load_csv(_oversized_csv())
    test_check(not oversized_result.accepted)
    test_check(oversized_result.message.count_codepoints() > 0)

    var old_key = imported.key_at(0)
    var old_rows = imported.row_count()
    var rejected = imported.load_csv("a,b\n1,not-a-number\n")
    test_check(not rejected.accepted)
    test_check(rejected.line == 2)
    test_check(imported.row_count() == old_rows)
    test_check(imported.key_at(0) == old_key)
    test_check(imported.selected_count() == 1)

    var duplicate = imported.load_csv("key,value\n4,1\n4,2\n")
    test_check(not duplicate.accepted)
    test_check(duplicate.line == 3)
    test_check(imported.row_count() == old_rows)

    var generated_keys = WorkbenchData()
    var generated_result = generated_keys.load_csv("value\n3\n4\n")
    test_check(generated_result.accepted)
    test_check(generated_keys.key_at(0) == 0)
    test_check(generated_keys.key_at(1) == 1)

    var invalid_header = generated_keys.load_csv("key\n1\n")
    test_check(not invalid_header.accepted)
    test_check(generated_keys.row_count() == 2)

    var no_header = WorkbenchData()
    var empty_result = no_header.load_csv("\n  \n")
    test_check(not empty_result.accepted)
    test_check(no_header.row_count() == 0)

    # Exercise the actual bounded path at the row limit and its first reject.
    var boundary = WorkbenchData()
    var accepted_boundary = boundary.load_csv(_csv_with_rows(100000))
    test_check(accepted_boundary.accepted)
    test_check(accepted_boundary.rows == 100000)
    test_check(boundary.row_count() == 100000)
    test_check(boundary.sort_visible("value", True))
    test_check(boundary.visible_value_at("value", 0) == 99999.0)
    var old_boundary_rows = boundary.row_count()
    var too_many = boundary.load_csv(_csv_with_rows(100001))
    test_check(not too_many.accepted)
    test_check(too_many.line == 100002)
    test_check(boundary.row_count() == old_boundary_rows)

    print("Moxi workbench-data test passed")
