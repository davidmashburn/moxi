"""In-process AppKit replay. No input source, visible window or external AX client."""

from std.ffi import external_call
from moxi import KEY_ENTER, KEY_SPACE, KEY_TAB
from moxi_demo.data_workbench import (
    DATA_WORKBENCH_IMPORT_PATH_ID as PATH,
    DATA_WORKBENCH_IMPORT_ID as IMPORT,
    DATA_WORKBENCH_FILTER_FIELD_ID as FILTER,
    DATA_WORKBENCH_THRESHOLD_ID as THRESHOLD,
    DATA_WORKBENCH_SORT_ID as SORT,
    DATA_WORKBENCH_TABLE_ROW_BASE as ROW,
    DATA_WORKBENCH_EXPORT_CSV_ID as EXPORT,
    DATA_WORKBENCH_TABLE_PORTAL_ID as TABLE,
)
from moxi_demo.workbench_files import read_workbench_csv
from workbench_replay import WorkbenchReplay, check


def focused(ui: WorkbenchReplay, target: Int) raises:
    var ax = external_call["workbench_ax_focus", Int32]()
    check(ui.app.focus_id() == target and ax == Int32(target),
          String("Expected focus ", target, ", got ", ui.app.focus_id(), " AX ", ax))


def editor(var text: String, start: Int, length: Int, marked: Int = 0) raises:
    check(external_call["workbench_matches", Int32](
        text.as_c_string_span().ptr(), Int32(start), Int32(length), Int32(marked)
    ) != 0, String("Unexpected editor text, selection or marked range for ", text))


def mark(mut ui: WorkbenchReplay, var text: String) raises:
    external_call["moxi_probe_editor_mark", NoneType](text.as_c_string_span().ptr())
    ui.drain()


def insert(mut ui: WorkbenchReplay, var text: String) raises:
    external_call["workbench_insert", NoneType](text.as_c_string_span().ptr())
    ui.drain()


def cancel(mut ui: WorkbenchReplay) raises:
    var pending = ui.window.event_queue_depth()
    external_call["workbench_cancel", NoneType]()
    check(ui.window.event_queue_depth() == pending, "Marked cancel escaped the field editor")
    ui.drain()


def press(mut ui: WorkbenchReplay, target: Int) raises:
    external_call["moxi_replay_press", NoneType](Int32(target))
    ui.drain()


def key(mut ui: WorkbenchReplay, code: Int) raises:
    external_call["moxi_replay_key", NoneType](Int32(code), Int32(0))
    ui.drain()


def history(mut ui: WorkbenchReplay, redo: Bool, expected: String, caret: Int) raises:
    external_call["workbench_history", NoneType](Int32(redo))
    editor(expected, caret, 0)
    ui.drain()
    check(ui.app.component.import_path_input.text == expected, "Native history missed the model")
    editor(expected, caret, 0)


def check_field_history(mut ui: WorkbenchReplay) raises:
    insert(ui, "aBz")
    for composing in [False, True]:
        external_call["moxi_probe_editor_select", NoneType](Int32(1), Int32(1))
        var replacement = String("📁Q")
        external_call["workbench_insert", NoneType](replacement.as_c_string_span().ptr())
        external_call["workbench_stale_frame", NoneType]()
        editor("a📁Qz", 4, 0)
        ui.drain()
        check(ui.app.component.import_path_input.text == "a📁Qz", "Native edit lost")
        external_call["moxi_probe_editor_select", NoneType](Int32(1), Int32(2))
        if composing:
            mark(ui, "か")
            mark(ui, "仮名文")
            editor("a仮名文Qz", 1, 1, 3)
            cancel(ui)
        editor("a📁Qz", 1, 2)
        history(ui, False, "aBz", 2)
        history(ui, True, "a📁Qz", 4)
        insert(ui, "X")
        history(ui, False, "a📁Qz", 4)
        history(ui, True, "a📁QXz", 5)
        external_call["moxi_probe_editor_select", NoneType](Int32(0), Int32(6))
        insert(ui, "aBz")
    external_call["moxi_probe_editor_select", NoneType](Int32(0), Int32(3))
    print("PASS ordinary and cancelled native history, stale frame, emoji and retype")


def main() raises:
    var ui = WorkbenchReplay()
    external_call["moxi_probe_focus", NoneType](Int32(PATH))
    ui.drain()
    focused(ui, PATH)
    check_field_history(ui)
    insert(ui, "📁-ABC.csv")
    # Native offsets are UTF-16. The leading emoji occupies two units.
    external_call["moxi_probe_editor_select", NoneType](Int32(3), Int32(3))
    mark(ui, "に")
    mark(ui, "日本")
    editor("📁-日本.csv", 3, 1, 2)
    external_call["moxi_replay_resize", NoneType](Float32(980), Float32(720))
    ui.drain()
    check(ui.app.root_bounds.width == 980, "Resize was not dispatched")
    var table = ui.app.view.bounds_for(TABLE)
    external_call["moxi_replay_scroll", NoneType](
        table.x + 10, table.y + 10, Float32(0), Float32(-120), Int32(0)
    )
    ui.drain()
    check(ui.app.component.table_scroll_offset() > 0, "Table did not scroll")
    external_call["moxi_replay_resize", NoneType](Float32(1180), Float32(820))
    ui.drain()
    focused(ui, PATH)
    check(ui.app.root_bounds.width == 1180, "Restore was not dispatched")
    editor("📁-日本.csv", 3, 1, 2)
    check(ui.app.component.import_path_input.text == "📁-ABC.csv", "Premature path commit")
    print("PASS marked path and focus through resize, table scroll and restore")
    cancel(ui)
    editor("📁-ABC.csv", 3, 3)
    mark(ui, "日本")
    insert(ui, "日本語")
    editor("📁-日本語.csv", 6, 0)
    check(ui.app.component.import_path_input.text == "📁-日本語.csv", "Path commit")
    history(ui, False, "📁-ABC.csv", 6)
    history(ui, True, "📁-日本語.csv", 6)
    mark(ui, "仮")
    cancel(ui)
    editor("📁-日本語.csv", 6, 0)
    check(ui.app.component.import_path_input.text == "📁-日本語.csv", "Cancel changed committed path")
    print("PASS cancellation restored selection and caret, replacement preserved suffix")

    press(ui, IMPORT)
    focused(ui, PATH)
    check(ui.app.component.total_row_count() == 12, "AX import")
    external_call["workbench_tab", NoneType]()
    ui.drain()
    focused(ui, IMPORT)
    key(ui, KEY_TAB)
    focused(ui, SORT)
    key(ui, KEY_ENTER)
    check(ui.app.component.sort_descending, "Return sort")
    var first = ui.app.component.data.visible_key_at(0)
    check(first == 10, "Expected largest value first")
    key(ui, KEY_SPACE)
    check(not ui.app.component.sort_descending, "Space sort")
    press(ui, SORT)
    check(ui.app.component.sort_descending and ui.app.component.data.visible_key_at(0) == first,
          "AX sort disagreed with Return")
    focused(ui, SORT)
    print("PASS AX import, Tab, Return, Space and AX sort", first)

    press(ui, ROW + ui.app.component.data.visible_source_index_at(0))
    check(ui.app.component.data.is_selected_key(first), "AX row selection")
    focused(ui, SORT)
    key(ui, KEY_TAB)
    focused(ui, EXPORT)
    key(ui, KEY_ENTER)
    check(ui.app.component.status_text().startswith("Saved 1 "), "Keyboard export")
    var csv = ui.app.component.selected_csv_text()
    var path = "📁-日本語.csv.selected.csv"
    check(read_workbench_csv(path) == csv, "Keyboard CSV contents")
    press(ui, FILTER)
    press(ui, EXPORT)
    check(ui.app.component.status_text().startswith("Saved 1 ") and
          read_workbench_csv(path) == csv, "AX export")
    print("PASS AX row selection and keyboard/AX export")

    external_call["moxi_probe_focus", NoneType](Int32(THRESHOLD))
    ui.drain()
    check(external_call["workbench_has_history", Int32]() == 0, "Path history reached threshold")
    external_call["moxi_probe_editor_select", NoneType](Int32(0), Int32(3))
    insert(ui, "10")
    check(ui.app.component.visible_row_count() == 3, "Expected three values over 10")
    external_call["moxi_probe_editor_select", NoneType](Int32(0), Int32(2))
    mark(ui, "漢")
    editor("漢", 0, 1, 1)
    check(ui.app.component.threshold_input.text == "10", "Premature filter commit")
    cancel(ui)
    editor("10", 0, 2)
    check(ui.app.component.threshold_input.text == "10" and
          ui.app.component.visible_row_count() == 3, "Cancel changed threshold")
    mark(ui, "漢")
    insert(ui, "漢")
    focused(ui, THRESHOLD)
    editor("漢", 1, 0)
    check(ui.app.component.status_text().startswith("Filter error") and
          ui.app.component.visible_row_count() == 3 and ui.app.component.data.is_selected_key(first),
          "Invalid threshold changed filter or selection")
    external_call["moxi_probe_editor_select", NoneType](Int32(0), Int32(1))
    insert(ui, "2")
    insert(ui, "0")
    editor("20", 2, 0)
    check(ui.app.component.threshold_input.text == "20" and
          ui.app.component.visible_row_count() == 2, "Correction failed")
    print("PASS numeric cancel, invalid commit, retained filter and ordinary typing")
    external_call["moxi_window_close", NoneType]()
    external_call["workbench_history_lifetime", NoneType]()
    print("PASS field history isolation across focus, close and window replacement")
