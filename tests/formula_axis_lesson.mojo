"""Hosted plot-axis lesson: shared layout, prepare geometry, and notation edits."""
from std.testing import assert_true, assert_equal
from moxi import Rect
from moxi.event import Event, CLICK_KIND, TEXT_INPUT_KIND
from moxi.geometry import Point
from moxi_math import open_math_font, close_math_font, MathFont, MathEditor, MathPosition, parse_math
from moxi_math.model import MAX_TOKEN_BYTES
from moxi_math.editor import MathCommand
from moxi_math.view import MATH_COMMAND_BASE, MATH_SOURCE, MathToolPanel
from moxi_demo.formula_catalog import FormulaHostedDemo
from moxi_demo.plot_axis_lesson import PlotAxis, PLOT_AXIS_MATH_CANVAS, PLOT_AXIS_PLOT_CANVAS, PLOT_AXIS_X, PLOT_AXIS_Y


def click(view_bounds: Rect, mut demo: FormulaHostedDemo, target: Int) raises:
    var view = demo.build(view_bounds)
    var bounds = view.bounds_for(target)
    assert_true(bounds.width > 0 and bounds.height > 0)
    var event = Event()
    event.kind = CLICK_KIND
    event.target = target
    event.position = Point(bounds.x + bounds.width / 2, bounds.y + bounds.height / 2)
    assert_true(demo.update(event, view))


def check_ranged_input() raises:
    var editor = MathEditor("frac(abc, d)")
    var leaf = editor.state.caret.id
    editor.state.set_caret(MathPosition(leaf, 2))
    editor.state.set_caret(MathPosition(leaf, 1), True)
    editor.state.insert("X")
    editor.state.command(MathCommand.UNDO)
    var revision = editor.state.document.revision
    var event = Event()
    event.kind = TEXT_INPUT_KIND
    event.replacement_start = 1
    event.replacement_end = 2
    var large = String()
    for _ in range(MAX_TOKEN_BYTES):
        large += "x"
    for invalid in ["a\x00b", large]:
        event.text = invalid
        assert_true(editor.route(event))
        assert_equal(editor.state.document.text(), "frac(abc, d)")
        assert_equal(editor.state.source.text, "frac(abc, d)")
        # NUL is rejected before editing. An overlong result instead
        # rolls back a transaction, which may invalidate the revision.
        if invalid != large:
            assert_equal(editor.state.document.revision, revision)
        assert_equal(editor.state.selection_anchor.id, leaf)
        assert_equal(editor.state.selection_anchor.offset, 2)
        assert_equal(editor.state.caret.id, leaf)
        assert_equal(editor.state.caret.offset, 1)
        assert_equal(len(editor.state.undo_stack), 0)
        assert_equal(len(editor.state.redo_stack), 1)
    editor.state.command(MathCommand.REDO)
    assert_equal(editor.state.document.text(), "frac(aXc, d)")
    event.text = "β"
    assert_true(editor.route(event))
    assert_equal(editor.state.document.text(), "frac(aβc, d)")
    assert_equal(parse_math(editor.state.source.text).text(), "frac(aβc, d)")
    event.text = ""
    assert_true(editor.route(event))
    assert_equal(editor.state.document.text(), "frac(ac, d)")
    editor.state.command(MathCommand.UNDO)
    assert_equal(editor.state.document.text(), "frac(aβc, d)")


def main() raises:
    open_math_font("assets/math/STIXTwoMath-Regular.otf")
    try:
        check_ranged_input()
        var demo = FormulaHostedDemo()
        var phone = Rect(0, 0, 390, 720)
        var phone_inset = Rect(12, 62, 390, 778)
        var landscape = Rect(0, 0, 844, 390)
        var short = Rect(0, 0, 390, 420)

        for bounds in [phone, phone_inset, landscape, short]:
            var view = demo.build(bounds)
            assert_true(view.bounds_for(MATH_COMMAND_BASE + MathCommand.TEXT.value).width > 0)
            assert_true(view.bounds_for(MathToolPanel.INSERT.id).width > 0)
            assert_true(view.bounds_for(PLOT_AXIS_MATH_CANVAS).width > 0)
        click(phone, demo, MathToolPanel.INSERT.id)
        var insert_view = demo.build(phone)
        assert_true(insert_view.bounds_for(MATH_COMMAND_BASE + MathCommand.ROOT.value).width > 0)
        demo.axes.editor.panel = MathToolPanel.CLOSED

        assert_true("x" in demo._document(PlotAxis.X).text())
        click(phone, demo, PLOT_AXIS_X)
        demo.axes.editor.state.focused = True
        click(phone, demo, MathToolPanel.INSERT.id)
        click(phone, demo, MATH_COMMAND_BASE + MathCommand.FRACTION.value)
        assert_true("frac" in demo.axes.editor.state.document.text())

        assert_true("frac(x" in demo.axes.editor.state.document.text())
        demo.axes.editor.prepare(demo.build(phone))
        var frac_snap = demo.axes.editor.layout.snapshot
        assert_true(len(frac_snap.rules) >= 1)
        assert_true(len(frac_snap.glyphs) > 0)
        var font = MathFont()
        var vinculum = frac_snap.rules[0]
        for rule in frac_snap.rules:
            if rule.width > vinculum.width:
                vinculum = rule
        var numerator_ink = False
        for g in frac_snap.glyphs:
            var top = g.y - font.metric(g.id, g.size, 1)
            var bottom = g.y + font.metric(g.id, g.size, 2)
            var crosses = top < vinculum.y + vinculum.height - 0.5 and bottom > vinculum.y + 0.5
            assert_true(not crosses)
            if bottom <= vinculum.y + 0.5:
                numerator_ink = True
                assert_true(g.x + g.advance <= vinculum.x + vinculum.width + 0.5)
                assert_true(g.x >= vinculum.x - 0.5)
        assert_true(numerator_ink)

        var inset_view = demo.build(phone_inset)
        demo.axes.editor.prepare(inset_view)
        var canvas = inset_view.bounds_for(PLOT_AXIS_MATH_CANVAS)
        assert_equal(demo.axes.editor.viewport.x, canvas.x)
        assert_equal(demo.axes.editor.viewport.y, canvas.y)
        assert_equal(demo.axes.editor.viewport.width, canvas.width)
        assert_equal(demo.axes.editor.viewport.height, canvas.height)
        assert_true(len(demo.axes.editor.layout.snapshot.glyphs) > 0)
        for g in demo.axes.editor.layout.snapshot.glyphs:
            assert_true(g.id > 0)

        click(phone, demo, PLOT_AXIS_Y)
        var y_doc = demo.axes.editor.state.document.text()
        click(phone, demo, PLOT_AXIS_X)
        assert_true("frac" in demo.axes.editor.state.document.text())
        click(phone, demo, PLOT_AXIS_Y)
        assert_equal(demo.axes.editor.state.document.text(), y_doc)

        click(phone, demo, MATH_COMMAND_BASE + MathCommand.TEXT.value)
        var text_view = demo.build(phone)
        var committed = Event()
        committed.kind = TEXT_INPUT_KIND
        committed.target = MATH_SOURCE
        committed.text = "z + 1"
        committed.replacement_start = 0
        committed.replacement_end = demo.axes.editor.state.source.text.count_codepoints()
        assert_true(demo.update(committed, text_view))
        assert_true("z" in demo.axes.editor.state.document.text())

        var land_view = demo.build(landscape)
        demo.axes.editor.prepare(land_view)
        var land_canvas = land_view.bounds_for(PLOT_AXIS_MATH_CANVAS)
        assert_equal(demo.axes.editor.viewport.y, land_canvas.y)

        demo.preview.prepare(demo.axes.editor, demo.axes.active, demo.axes.inactive)
        assert_true(demo.preview.x.snapshot.height > demo.preview.x.snapshot.width * 0.2)
        assert_true(len(demo.preview.x.snapshot.rules) >= 1)
        var plot_canvas = demo.build(phone_inset).bounds_for(PLOT_AXIS_PLOT_CANVAS)
        assert_true(len(demo.scene(plot_canvas, PLOT_AXIS_PLOT_CANVAS).commands) > 0)
        print("PASS formula axis lesson")
    finally:
        close_math_font()