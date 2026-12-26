"""Route synthetic NSTextInputClient callbacks through the desktop math FIFO."""
from std.ffi import external_call
from std.testing import assert_equal, assert_true
from moxi import Rect
from moxi.geometry import Point
from moxi.event import (
    Event, KeyEvent, KEY_DOWN_KIND, KEY_RIGHT, KEY_LEFT, MOD_SHIFT, MOD_COMMAND, NONE_KIND,
    COMPOSITION_UPDATE_KIND, COMPOSITION_END_KIND, TEXT_INPUT_KIND, CLICK_KIND, POINTER_DOWN_KIND, POINTER_MOVE_KIND,
)
from moxi_math import MathEditor, MathPosition, open_math_font, close_math_font, poll_math_event
from moxi_math.editor import MathCommand
from moxi_math.view import MATH_COMMAND_BASE, MATH_SOURCE, MATH_SEARCH
from moxi_demo.plot_axis_lesson import (
    PlotAxisEditors, PLOT_AXIS_X, PLOT_AXIS_Y, build_plot_axis_column, plot_axis_update,
)


def publish(mut axes: PlotAxisEditors) raises:
    var view = build_plot_axis_column(axes, Rect(0, 0, 390, 720))
    axes.editor.prepare(view)
    axes.editor.begin_presentation()
    axes.editor.end_presentation()


def click(mut axes: PlotAxisEditors, target: Int) raises:
    var event = Event()
    event.kind = CLICK_KIND
    event.target = target
    assert_true(plot_axis_update(axes, event, build_plot_axis_column(axes, Rect(0, 0, 390, 720))))


def mark(var value: String = "x", start: Int = 1, length: Int = 1):
    external_call["moxi_math_probe_mark", NoneType](value.as_c_string_span().ptr(), Int32(start), Int32(length))


def commit(var value: String = "X"):
    external_call["moxi_math_probe_commit", NoneType](value.as_c_string_span().ptr())


def queries(var value: String, start: Int, length: Int, cursor: Int) -> Bool:
    return external_call["moxi_math_probe_queries", Int32](
        value.as_c_string_span().ptr(), Int32(start), Int32(length), Int32(cursor)
    ) != 0


def route(mut axes: PlotAxisEditors, kind: Int) raises:
    var event = poll_math_event()
    assert_equal(event.kind, kind)
    assert_true(axes.editor.route(event))


def setup(source: String = "abc") raises -> PlotAxisEditors:
    var axes = PlotAxisEditors()
    axes.editor = MathEditor(source)
    for _ in range(3):
        assert_true(axes.editor.route(Event(KeyEvent(KEY_RIGHT))))
    assert_equal(axes.editor.state.caret.offset, 3)
    axes.inactive = axes.editor.state
    publish(axes)
    return axes^


def assert_selection(editor: MathEditor, caret: MathPosition, anchor: MathPosition, selected: Int) raises:
    assert_equal(editor.state.caret.id, caret.id)
    assert_equal(editor.state.caret.offset, caret.offset)
    assert_equal(editor.state.selection_anchor.id, anchor.id)
    assert_equal(editor.state.selection_anchor.offset, anchor.offset)
    assert_equal(editor.state.selected, selected)


def finish_replacement(
    mut axes: PlotAxisEditors, source: String, expected: String,
    offset: Int = 2, explicit: Bool = True,
) raises:
    var caret = axes.editor.state.caret
    var anchor = axes.editor.state.selection_anchor
    var selected = axes.editor.state.selected
    assert_equal(axes.editor.state.document.text(), source)
    assert_equal(len(axes.editor.state.undo_stack), 0)
    commit()
    route(axes, COMPOSITION_END_KIND)
    var event = poll_math_event()
    assert_equal(event.kind, TEXT_INPUT_KIND)
    assert_equal(event.replacement_start, 1 if explicit else -1)
    assert_equal(event.replacement_end, 2 if explicit else -1)
    assert_true(axes.editor.route(event))
    print(source, "selected", selected, "anchor", anchor.id, anchor.offset,
          "bounds", event.replacement_start, event.replacement_end,
          "result", axes.editor.state.document.text(), "undo depth", len(axes.editor.state.undo_stack))
    assert_equal(axes.editor.state.document.text(), expected)
    assert_equal(len(axes.editor.state.undo_stack), 1)
    assert_equal(axes.editor.state.caret.offset, offset)
    assert_equal(axes.editor.state.selected, -1)
    assert_equal(axes.editor.state.selection_anchor.id, -1)
    axes.editor.state.command(MathCommand.UNDO)
    assert_equal(axes.editor.state.document.text(), source)
    assert_equal(len(axes.editor.state.undo_stack), 0)
    assert_equal(len(axes.editor.state.redo_stack), 1)
    assert_selection(axes.editor, caret, anchor, selected)
    axes.editor.state.command(MathCommand.REDO)
    assert_equal(axes.editor.state.document.text(), expected)
    assert_equal(axes.editor.state.caret.offset, offset)
    assert_equal(axes.editor.state.selected, -1)
    assert_equal(axes.editor.state.selection_anchor.id, -1)
    assert_equal(len(axes.editor.state.undo_stack), 1)
    axes.editor.state.command(MathCommand.UNDO)
    assert_equal(axes.editor.state.document.text(), source)
    assert_selection(axes.editor, caret, anchor, selected)
    assert_equal(poll_math_event().kind, NONE_KIND)


def check_replacement(mut axes: PlotAxisEditors, source: String, expected: String, utf16_length: Int = 1) raises:
    var caret = axes.editor.state.caret
    var anchor = axes.editor.state.selection_anchor
    var selected = axes.editor.state.selected
    mark("x", 1, utf16_length)
    route(axes, COMPOSITION_UPDATE_KIND)
    publish(axes)
    assert_true(queries("axc", 1, 1, 2))
    assert_selection(axes.editor, caret, anchor, selected)
    finish_replacement(axes, source, expected)


def replacement(source: String, expected: String) raises -> Bool:
    var axes = setup(source)
    check_replacement(axes, source, expected)
    return True


def selected_replacements(source: String, expected: String, utf16_length: Int = 1) raises:
    for structural in [False, True]:
        var axes = setup(source)
        assert_true(axes.editor.route(Event(KeyEvent(97, MOD_COMMAND) if structural else KeyEvent(KEY_LEFT, MOD_SHIFT))))
        assert_true(axes.editor.state.selected >= 0 if structural else axes.editor.state.has_text_selection())
        publish(axes)
        # The explicit middle range differs from either original selection.
        check_replacement(axes, source, expected, utf16_length)
    print("PASS structural and backwards selections, explicit preview, Undo and Redo", source)


def cross_selection_replacement(source: String, expected: String) raises:
    var axes = PlotAxisEditors()
    axes.editor = MathEditor(source)
    var root = axes.editor.state.document.root
    var top = axes.editor.state.document.nodes[root].children[0]
    var bottom = axes.editor.state.document.nodes[root].children[1]
    axes.editor.state.set_caret(MathPosition(axes.editor.state.document.nodes[top].id, 1))
    axes.editor.state.set_caret(MathPosition(axes.editor.state.document.nodes[bottom].id, 3), True)
    assert_true(axes.editor.state.has_range_selection() and not axes.editor.state.has_text_selection())
    publish(axes)
    check_replacement(axes, source, expected)
    print("PASS cross-leaf selection retains explicit leaf range and directed history", source)


def ordinary_selection_replacements(source: String, text_expected: String) raises:
    for structural in [False, True]:
        var axes = setup(source)
        assert_true(axes.editor.route(Event(KeyEvent(97, MOD_COMMAND) if structural else KeyEvent(KEY_LEFT, MOD_SHIFT))))
        publish(axes)
        finish_replacement(axes, source, "X" if structural else text_expected, 1 if structural else 3, False)
    print("PASS ordinary structural/text selection replacement and directed history", source)


def queued_selection_replacement(source: String, expected: String, explicit: Bool) raises:
    var axes = setup(source)
    external_call["moxi_math_probe_select_all", NoneType]()
    mark("x", 1 if explicit else -1, 1 if explicit else 0)
    route(axes, KEY_DOWN_KIND)
    assert_equal(axes.editor.state.selected, axes.editor.state.document.nodes[axes.editor.state.document.root].id)
    var caret = axes.editor.state.caret
    var anchor = axes.editor.state.selection_anchor
    var selected = axes.editor.state.selected
    route(axes, COMPOSITION_UPDATE_KIND)
    publish(axes)
    if explicit:
        assert_true(queries("axc", 1, 1, 2))
    assert_selection(axes.editor, caret, anchor, selected)
    finish_replacement(axes, source, expected if explicit else "X", 2 if explicit else 1, explicit)
    print("PASS queued select-all, marked input and directed history", source, explicit)


def switch_axis() raises -> Bool:
    var axes = setup()
    mark()
    route(axes, COMPOSITION_UPDATE_KIND)
    click(axes, PLOT_AXIS_Y)
    publish(axes)
    var cleared = queries("abc", -1, 0, 3) and axes.inactive.composition == ""
    commit("q")
    route(axes, COMPOSITION_END_KIND)
    route(axes, TEXT_INPUT_KIND)
    print("axis retired", cleared, "fresh input", axes.editor.state.document.text())
    assert_equal(axes.editor.state.document.text(), "abcq")
    assert_equal(axes.inactive.document.text(), "abc")
    assert_equal(len(axes.inactive.undo_stack), 0)
    return cleared


def owner_changes() raises:
    for queued_commit in [False, True]:
        var axes = setup()
        mark()
        if queued_commit:
            commit()
        # Swap twice without a frame or a FIFO drain in between.
        click(axes, PLOT_AXIS_Y)
        click(axes, PLOT_AXIS_X)
        publish(axes)
        assert_equal(poll_math_event().kind, NONE_KIND)
        assert_true(queries("abc", -1, 0, 3))
        mark("y", 0, 1)
        route(axes, COMPOSITION_UPDATE_KIND)
        commit()
        route(axes, COMPOSITION_END_KIND)
        route(axes, TEXT_INPUT_KIND)
        assert_equal(axes.editor.state.document.text(), "Xbc")
        assert_equal(axes.inactive.document.text(), "abc")

    var axes = setup()
    var toggle = MATH_COMMAND_BASE + MathCommand.TEXT.value
    mark()
    route(axes, COMPOSITION_UPDATE_KIND)
    click(axes, toggle)
    publish(axes)
    # TEXT is guarded while composition is active. Preserve both sides.
    assert_true(not axes.editor.state.text_mode)
    assert_equal(axes.editor.state.composition, "x")
    assert_true(queries("axc", 1, 1, 2))
    external_call["moxi_math_probe_cancel", NoneType]()
    route(axes, COMPOSITION_END_KIND)
    assert_equal(len(axes.editor.state.undo_stack), 0)
    # A callback not yet drained must not reappear after a mode round trip.
    mark()
    commit()
    click(axes, toggle)
    assert_true(axes.editor.state.text_mode)
    click(axes, toggle)
    publish(axes)
    assert_true(not axes.editor.state.text_mode)
    assert_equal(poll_math_event().kind, NONE_KIND)
    assert_true(queries("abc", -1, 0, 3))
    assert_true(axes.editor.route(Event(KeyEvent(KEY_LEFT))))
    assert_equal(axes.editor.state.caret.offset, 2)
    print("PASS identical axes, undrained mark/commit, mode guard, cancel and round trip")


def unicode_and_selection() raises:
    var axes = setup("a😀c")
    mark("x", 2, 1)  # Inside the surrogate pair.
    mark("x", 1, 4)  # Beyond the end.
    assert_equal(poll_math_event().kind, NONE_KIND)
    assert_true(queries("a😀c", -1, 0, 4))
    mark("x", 1, 2)
    route(axes, COMPOSITION_UPDATE_KIND)
    assert_true(queries("axc", 1, 1, 2))
    mark("😃", -1)
    route(axes, COMPOSITION_UPDATE_KIND)
    assert_true(queries("a😃c", 1, 2, 3))
    commit()
    route(axes, COMPOSITION_END_KIND)
    route(axes, TEXT_INPUT_KIND)
    assert_equal(axes.editor.state.document.text(), "aXc")
    axes.editor.state.command(MathCommand.UNDO)
    publish(axes)
    assert_true(queries("a😀c", -1, 0, 4))
    mark("x", 0, 4)
    route(axes, COMPOSITION_UPDATE_KIND)
    assert_true(queries("x", 0, 1, 1))
    external_call["moxi_math_probe_cancel", NoneType]()
    route(axes, COMPOSITION_END_KIND)
    assert_true(queries("a😀c", -1, 0, 4))
    assert_true(axes.editor.route(Event(KeyEvent(KEY_LEFT, MOD_SHIFT))))
    publish(axes)
    mark("x", -1)
    route(axes, COMPOSITION_UPDATE_KIND)
    assert_true(queries("a😀x", 3, 1, 4))
    commit()
    route(axes, COMPOSITION_END_KIND)
    route(axes, TEXT_INPUT_KIND)
    assert_equal(axes.editor.state.document.text(), "a😀X")
    axes.editor.state.command(MathCommand.UNDO)
    assert_equal(axes.editor.state.selection_anchor.offset, 3)
    assert_equal(axes.editor.state.caret.offset, 2)
    print("PASS UTF-16, revised mark, shortened draft, invalid endpoints and backwards selection")


def other_transitions() raises:
    var axes = setup()
    var view = build_plot_axis_column(axes, Rect(0, 0, 390, 720))
    var event = Event()
    event.kind = POINTER_DOWN_KIND
    event.target = MATH_SOURCE
    mark()
    route(axes, COMPOSITION_UPDATE_KIND)
    assert_true(axes.editor.update(event, view))
    publish(axes)
    assert_true(not axes.editor.state.text_mode)
    assert_true(queries("axc", 1, 1, 2))
    event.target = MATH_SEARCH
    assert_true(axes.editor.update(event, view))
    assert_equal(axes.editor.state.composition, "")
    assert_equal(poll_math_event().kind, NONE_KIND)
    axes.editor.state.focused = True
    publish(axes)
    assert_true(queries("abc", -1, 0, 3))

    mark("x", 1, 0)
    route(axes, COMPOSITION_UPDATE_KIND)
    assert_true(queries("axbc", 1, 1, 2))
    commit()
    route(axes, COMPOSITION_END_KIND)
    route(axes, TEXT_INPUT_KIND)
    assert_equal(axes.editor.state.document.text(), "aXbc")
    axes.editor.state.command(MathCommand.UNDO)
    publish(axes)
    mark()
    route(axes, COMPOSITION_UPDATE_KIND)
    commit("")
    route(axes, COMPOSITION_END_KIND)
    route(axes, TEXT_INPUT_KIND)
    assert_equal(axes.editor.state.document.text(), "ac")
    axes.editor.state.command(MathCommand.UNDO)
    assert_equal(axes.editor.state.document.text(), "abc")
    print("PASS source pointer guard, search blur, zero-width insertion and empty commit")


def retired_queue() -> Bool:
    var empty = poll_math_event().kind == NONE_KIND
    while poll_math_event().kind != NONE_KIND:
        pass
    return empty


def history_owner(keyboard: Bool) raises -> Bool:
    var axes = setup()
    var toggle = MATH_COMMAND_BASE + MathCommand.TEXT.value
    click(axes, toggle)
    click(axes, toggle)
    publish(axes)
    mark()
    commit()
    if keyboard:
        assert_true(axes.editor.route(Event(KeyEvent(122, MOD_COMMAND))))
    else:
        click(axes, MATH_COMMAND_BASE + MathCommand.UNDO.value)
    assert_true(axes.editor.state.text_mode)
    click(axes, MATH_COMMAND_BASE + MathCommand.REDO.value)
    publish(axes)
    assert_true(not axes.editor.state.text_mode)
    var cleared = retired_queue()
    print("Mode round trip cleared queued replacement", keyboard, cleared)
    return cleared


def unchanged_owner() raises:
    var axes = setup()
    mark()
    commit()
    # Undo with empty history leaves the original target intact.
    click(axes, MATH_COMMAND_BASE + MathCommand.UNDO.value)
    route(axes, COMPOSITION_UPDATE_KIND)
    route(axes, COMPOSITION_END_KIND)
    route(axes, TEXT_INPUT_KIND)
    assert_equal(axes.editor.state.document.text(), "aXc")
    assert_equal(len(axes.editor.state.undo_stack), 1)


def same_mode_owner(undo: Bool) raises -> Bool:
    var axes = PlotAxisEditors()
    axes.editor = MathEditor("frac(abc, abc)")
    var root = axes.editor.state.document.root
    var top = axes.editor.state.document.nodes[root].children[0]
    var bottom = axes.editor.state.document.nodes[root].children[1]
    axes.editor.state.focus(top, True)
    axes.editor.state.focused = True
    publish(axes)
    if undo:
        axes.editor.state.insert("q")
        root = axes.editor.state.document.root
        bottom = axes.editor.state.document.nodes[root].children[1]
        axes.editor.state.focus(bottom, True)
        publish(axes)
    mark()
    commit()
    if undo:
        assert_true(axes.editor.route(Event(KeyEvent(122, MOD_COMMAND))))
        assert_equal(len(axes.editor.state.redo_stack), 1)
    else:
        click(axes, MATH_COMMAND_BASE + MathCommand.COMPLEMENT.value)
    root = axes.editor.state.document.root
    var child = axes.editor.state.document.nodes[root].children[0 if undo else 1]
    assert_equal(axes.editor.state.caret.id, axes.editor.state.document.nodes[child].id)
    publish(axes)
    var cleared = retired_queue()
    assert_equal(axes.editor.state.document.text(), "frac(abc, abc)")
    assert_equal(len(axes.editor.state.undo_stack), 0)
    print("Same-mode command cleared queued replacement", undo, cleared)
    return cleared


def drag_owner(committed: Bool) raises -> Bool:
    var axes = PlotAxisEditors()
    axes.editor = MathEditor("frac(abc, abc)")
    var root = axes.editor.state.document.root
    var top = axes.editor.state.document.nodes[root].children[0]
    var bottom = axes.editor.state.document.nodes[root].children[1]
    axes.editor.state.focus(top, True)
    axes.editor.state.focused = True
    publish(axes)
    var event = Event()
    for index in range(2):
        var target = MathPosition(axes.editor.state.document.nodes[top if index == 0 else bottom].id, 3 - index)
        var bounds = axes.editor.layout.snapshot.caret(target)
        event.kind = POINTER_DOWN_KIND if index == 0 else POINTER_MOVE_KIND
        event.position = Point(
            axes.editor.viewport.x + 16 + bounds.x * axes.editor.zoom - axes.editor.scroll_x,
            axes.editor.viewport.y + 16 + (bounds.y + bounds.height / 2) * axes.editor.zoom,
        )
        assert_true(axes.editor.route(event))
        assert_equal(axes.editor.state.caret.id, target.id)
        assert_equal(axes.editor.state.caret.offset, target.offset)
        if index == 0:
            mark()
            if committed:
                commit()
    assert_equal(axes.editor.state.selection_anchor.id, axes.editor.state.document.nodes[top].id)
    assert_equal(axes.editor.state.selection_anchor.offset, 3)
    var cleared = retired_queue()
    assert_equal(axes.editor.state.composition, "")
    assert_equal(axes.editor.state.document.text(), "frac(abc, abc)")
    assert_equal(len(axes.editor.state.undo_stack), 0)
    print("Drag cleared queued mark", committed, cleared)
    return cleared


def pointer_owner(routed: Bool) raises -> Bool:
    var axes = PlotAxisEditors()
    axes.editor = MathEditor("frac(abc, abc)")
    var root = axes.editor.state.document.root
    var top = axes.editor.state.document.nodes[root].children[0]
    var bottom = axes.editor.state.document.nodes[root].children[1]
    axes.editor.state.focus(top, True)
    axes.editor.state.focused = True
    publish(axes)
    var target = MathPosition(axes.editor.state.document.nodes[bottom].id, 3)
    var bounds = axes.editor.layout.snapshot.caret(target)
    var event = Event()
    event.kind = POINTER_DOWN_KIND
    event.position = Point(
        axes.editor.viewport.x + 16 + bounds.x * axes.editor.zoom - axes.editor.scroll_x,
        axes.editor.viewport.y + 16 + (bounds.y + bounds.height / 2) * axes.editor.zoom,
    )
    mark()
    if routed:
        route(axes, COMPOSITION_UPDATE_KIND)
    commit()
    assert_true(plot_axis_update(axes, event, build_plot_axis_column(axes, Rect(0, 0, 390, 720))))
    assert_equal(axes.editor.state.caret.id, target.id)
    var cleared = retired_queue()
    print("Leaf switch cleared queued replacement", routed, cleared)
    if cleared:
        commit("q")
        route(axes, COMPOSITION_END_KIND)
        route(axes, TEXT_INPUT_KIND)
        assert_equal(axes.editor.state.document.text(), "frac(abc, abcq)")
    return cleared


def queued_navigation(marked: Bool) raises:
    var axes = setup()
    external_call["moxi_math_probe_arrow_pair", NoneType]()
    if marked:
        mark("x", -1, 0)
    commit()
    route(axes, KEY_DOWN_KIND)
    assert_equal(axes.editor.state.caret.offset, 2)
    route(axes, KEY_DOWN_KIND)
    assert_equal(axes.editor.state.caret.offset, 3)
    if marked:
        route(axes, COMPOSITION_UPDATE_KIND)
    route(axes, COMPOSITION_END_KIND)
    route(axes, TEXT_INPUT_KIND)
    assert_equal(poll_math_event().kind, NONE_KIND)
    assert_equal(axes.editor.state.document.text(), "abcX")
    assert_equal(len(axes.editor.state.undo_stack), 1)
    axes.editor.state.command(MathCommand.UNDO)
    assert_equal(axes.editor.state.document.text(), "abc")


def queued_preedit(typing: Bool) raises:
    var axes = setup()
    if typing:
        commit("q")
    else:
        external_call["moxi_math_probe_left", NoneType]()
    mark("x", -1, 0)
    if typing:
        route(axes, COMPOSITION_END_KIND)
        route(axes, TEXT_INPUT_KIND)
    else:
        route(axes, KEY_DOWN_KIND)
    route(axes, COMPOSITION_UPDATE_KIND)
    publish(axes)
    assert_equal(axes.editor.state.composition, "x")
    assert_equal(poll_math_event().kind, NONE_KIND)
    if typing:
        assert_true(queries("abcqx", 4, 1, 5))
    else:
        assert_true(queries("abxc", 2, 1, 3))
    commit()
    route(axes, COMPOSITION_END_KIND)
    route(axes, TEXT_INPUT_KIND)
    assert_equal(axes.editor.state.document.text(), "abcqX" if typing else "abXc")


def queued_leaf_change(marked: Bool, explicit: Bool, same_text: Bool, across_frame: Bool = False) raises:
    var axes = PlotAxisEditors()
    var source = String("frac(abc, abc)" if same_text else "frac(abc, def)")
    axes.editor = MathEditor(source)
    var root = axes.editor.state.document.root
    var top = axes.editor.state.document.nodes[root].children[0]
    var bottom = axes.editor.state.document.nodes[root].children[1]
    axes.editor.state.focus(top, True)
    axes.editor.state.focused = True
    publish(axes)
    external_call["moxi_math_probe_right", NoneType]()
    if marked:
        mark("x", 1 if explicit else -1, 1 if explicit else 0)
        if explicit:
            assert_true(queries("axc", 1, 1, 2))
    if across_frame:
        route(axes, KEY_DOWN_KIND)
        route(axes, COMPOSITION_UPDATE_KIND)
        publish(axes)
        assert_equal(axes.editor.state.composition, "x")
        assert_equal(poll_math_event().kind, NONE_KIND)
        assert_true(queries("xabc" if same_text else "xdef", 0, 1, 1))
        commit()
    else:
        commit()
        route(axes, KEY_DOWN_KIND)
    assert_equal(axes.editor.state.caret.id, axes.editor.state.document.nodes[bottom].id)
    assert_equal(axes.editor.state.caret.offset, 0)
    while True:
        var event = poll_math_event()
        if event.kind == NONE_KIND:
            break
        assert_true(axes.editor.route(event))
    print("Cross-leaf input", marked, explicit, axes.editor.state.document.text())
    if explicit:
        assert_equal(axes.editor.state.document.text(), source)
        assert_equal(len(axes.editor.state.undo_stack), 0)
        assert_equal(axes.editor.state.composition, "")
        publish(axes)
        commit("q")
        route(axes, COMPOSITION_END_KIND)
        route(axes, TEXT_INPUT_KIND)
        assert_equal(axes.editor.state.document.text(), "frac(abc, qabc)" if same_text else "frac(abc, qdef)")
    else:
        assert_equal(axes.editor.state.document.text(), "frac(abc, Xabc)" if same_text else "frac(abc, Xdef)")
    assert_equal(len(axes.editor.state.undo_stack), 1)
    axes.editor.state.command(MathCommand.UNDO)
    assert_equal(axes.editor.state.document.text(), source)


def main() raises:
    open_math_font("assets/math/STIXTwoMath-Regular.otf")
    try:
        var token = replacement("abc", "aXc")
        var error_leaf = replacement('error("abc")', 'error("aXc")')
        selected_replacements("abc", "aXc")
        selected_replacements('error("abc")', 'error("aXc")')
        selected_replacements("a😀c", "aXc", 2)
        selected_replacements('error("a😀c")', 'error("aXc")', 2)
        cross_selection_replacement("frac(abc, abc)", "frac(abc, aXc)")
        cross_selection_replacement('frac(abc, error("abc"))', 'frac(abc, error("aXc"))')
        ordinary_selection_replacements("abc", "abX")
        ordinary_selection_replacements('error("abc")', 'error("abX")')
        for explicit in [False, True]:
            queued_selection_replacement("abc", "aXc", explicit)
            queued_selection_replacement('error("abc")', 'error("aXc")', explicit)
        var retired = switch_axis()
        assert_true(token and error_leaf and retired)
        owner_changes()
        var cleared = history_owner(False)
        cleared = history_owner(True) and cleared
        cleared = pointer_owner(False) and cleared
        cleared = pointer_owner(True) and cleared
        unchanged_owner()
        cleared = same_mode_owner(False) and cleared
        cleared = same_mode_owner(True) and cleared
        cleared = drag_owner(False) and cleared
        cleared = drag_owner(True) and cleared
        assert_true(cleared)
        unicode_and_selection()
        other_transitions()
        queued_navigation(False)
        queued_navigation(True)
        for i in range(2):
            queued_preedit(i == 1)
            queued_leaf_change(False, False, i == 1)
            queued_leaf_change(True, False, i == 1)
            queued_leaf_change(True, True, i == 1)
            queued_leaf_change(True, False, i == 1, True)
    finally:
        close_math_font()
    print("PASS math marked input")
