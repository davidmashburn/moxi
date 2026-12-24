"""Checked export regression; build with workbench_export_write_host.c."""

from std.ffi import external_call
from std.os import listdir, stat
from temporary_files import check_in_temporary_directory
from moxi import (
    App, Event, Point, PointerEvent, POINTER_DOWN_KIND, POINTER_UP_KIND, Rect, test_check,
)
from moxi_demo.data_workbench import (
    DATA_WORKBENCH_EXPORT_CSV_ID, DATA_WORKBENCH_EXPORT_SVG_ID, DataWorkbenchState,
)
from moxi_demo.workbench_files import write_workbench_export

comptime NO_FAULT = 0
comptime OPEN_FAILURE = 1
comptime SHORT_THEN_EIO = 2
comptime TRANSIENT_SHORT = 3
comptime ZERO_PROGRESS = 4
comptime CLOSE_FAILURE = 5
comptime EMPTY_CLOSE_FAILURE = 6
comptime WRITE_AND_CLOSE_FAILURE = 7


def _read(path: String) raises -> String:
    with open(path, "r") as source:
        return source.read()


def _check_fault(root: String, suffix: String, fault: Int) raises -> Bool:
    var path = root + suffix
    var old = "previous bytes\n"
    # The first seven bytes split the rocket's UTF-8 encoding.
    var payload = "x,λ,🚀,value\n1,2,3,4\n"
    if fault == EMPTY_CLOSE_FAILURE:
        payload = ""
    write_workbench_export(path, old)
    var before_count = len(listdir(root))
    external_call["moxi_export_test_arm", NoneType](path.as_c_string_span().ptr(), Int32(fault))
    var caught = False
    var error = String()
    try:
        write_workbench_export(path, payload)
    except e:
        error = String(e)
        caught = True
    var hit = external_call["moxi_export_test_hit", Int32]()
    var closes = external_call["moxi_export_test_closes", Int32]()
    var closed = external_call["moxi_export_test_closed", Int32]()
    external_call["moxi_export_test_arm", NoneType](path.as_c_string_span().ptr(), Int32(NO_FAULT))
    var expected_hits = 2 if fault == WRITE_AND_CLOSE_FAILURE else 1
    var expected_closes = 0 if fault == OPEN_FAILURE else 1
    var valid = Int(hit) == expected_hits and closed == 1 and Int(closes) == expected_closes
    valid = valid and len(listdir(root)) == before_count
    if fault == WRITE_AND_CLOSE_FAILURE:
        valid = valid and error == "Could not write the complete export"
    if fault == CLOSE_FAILURE or fault == EMPTY_CLOSE_FAILURE:
        valid = valid and error == "Could not close the export file"
        valid = valid and _read(path) == payload
    if fault == TRANSIENT_SHORT:
        valid = valid and not caught and Int(stat(path).st_size) == payload.byte_length() and _read(path) == payload
    else:
        valid = valid and caught
    if fault == OPEN_FAILURE:
        valid = valid and _read(path) == old
    print(
        "EXPORT", suffix, fault, "caught", caught, "hits", hit,
        "closed", closed, "closes", closes, "PASS", valid,
    )
    # Make a no-op retry detectable even if the initial bytes were complete.
    write_workbench_export(path, old)
    write_workbench_export(path, payload)
    test_check(_read(path) == payload)
    return valid


def _click_export(mut app: App[DataWorkbenchState], action: Int):
    var bounds = app.view.bounds_for(action)
    var point = Point(bounds.x + 2, bounds.y + 2)
    test_check(app.dispatch(Event(PointerEvent(POINTER_DOWN_KIND, point))))
    test_check(app.dispatch(Event(PointerEvent(POINTER_UP_KIND, point))))


def _check_action(root: String, action: Int, suffix: String, error_prefix: String) raises:
    var state = DataWorkbenchState()
    var source = root + "/input.csv"
    state.import_path_input.set_text(source)
    var app = App[DataWorkbenchState](state^, Rect(0, 0, 1180, 820))
    var path = source + suffix
    external_call["moxi_export_test_arm", NoneType](path.as_c_string_span().ptr(), Int32(CLOSE_FAILURE))
    _click_export(app, action)
    var hit = external_call["moxi_export_test_hit", Int32]()
    external_call["moxi_export_test_arm", NoneType](path.as_c_string_span().ptr(), Int32(NO_FAULT))
    test_check(hit == 1 and app.component.status_text().startswith(error_prefix))

    # A successful retry must replace the file as well as clear the error.
    var expected = app.component.selected_csv_text() if action == DATA_WORKBENCH_EXPORT_CSV_ID else app.component.svg_text()
    test_check(expected.byte_length() > 0)
    write_workbench_export(path, "retry sentinel")
    _click_export(app, action)
    test_check(app.component.status_text().startswith("Saved "))
    test_check(_read(path) == expected)
    print("PASS export action error and retry", suffix)


def _check_files(root: String) raises:
    var valid = True
    for target in range(2):
        var suffix = "/selected.csv" if target == 0 else "/scatter.svg"
        for fault in range(OPEN_FAILURE, WRITE_AND_CLOSE_FAILURE + 1):
            var result = _check_fault(root, suffix, fault)
            valid = result and valid
    var empty = root + "/empty.csv"
    write_workbench_export(empty, "old")
    write_workbench_export(empty, "")
    test_check(_read(empty) == "")
    test_check(valid)
    _check_action(root, DATA_WORKBENCH_EXPORT_CSV_ID, ".selected.csv", "CSV export error:")
    _check_action(root, DATA_WORKBENCH_EXPORT_SVG_ID, ".scatter.svg", "SVG export error:")
    print("PASS checked export writes, descriptor cleanup, UTF-8 and retries")


def main() raises:
    check_in_temporary_directory(_check_files)
