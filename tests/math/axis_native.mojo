"""Native AppKit regression for plot axis switching, typing, per-axis undo, and AX notation."""
from std.ffi import external_call
from std.testing import assert_equal, assert_true
from moxi import App, Rect, WindowConfig
from moxi.macos import MacOSRenderer, MacOSWindow, MacOSCanvasSceneRenderer
from moxi_math import MathEditorState, open_math_font, close_math_font
from moxi_math.editor import MathCommand
from moxi_math.view import MATH_COMMAND_BASE, MATH_CANVAS, MathToolPanel
from moxi.event import MOD_COMMAND
from axis_demo import (
    AxisPreview,
    PlotAxisLabelDemo,
    PlotAxis,
    present_axis_editor_frame,
    pump_axis_events,
    _preview_plot,
    MATH_PLOT_PREVIEW,
    MATH_AXIS_X,
    MATH_AXIS_Y,
)


def pump(
    mut app: App[PlotAxisLabelDemo],
    mut window: MacOSWindow,
    mut renderer: MacOSRenderer,
    mut graph: MacOSCanvasSceneRenderer,
    mut layout: AxisPreview,
) raises:
    pump_axis_events(app, window)
    present_axis_editor_frame(app, renderer, graph, layout)


def native_click(mut app: App[PlotAxisLabelDemo], target: Int, phase: Int) raises:
    var bounds = app.view.bounds_for(target)
    assert_equal(
        external_call["moxi_math_probe_mouse", Int32](
            bounds.x + bounds.width / 2,
            bounds.y + bounds.height / 2,
            Int32(phase),
        ),
        1,
    )


def click_control_native(mut app: App[PlotAxisLabelDemo], target: Int) raises:
    native_click(app, target, 0)
    native_click(app, target, 2)


def native_key(text: String, modifiers: Int = 0, source: Int = 0) raises:
    var chars = text
    var ptr = chars.as_c_string_span()
    assert_equal(external_call["moxi_math_probe_key", Int32](ptr.ptr(), Int32(modifiers), Int32(source)), 1)


def expect_notation(axis: Int, expected: String) raises:
    var text = expected
    var ptr = text.as_c_string_span()
    assert_equal(external_call["axis_ax_notation_equals", Int32](Int32(axis), ptr.ptr()), 1)


def main() raises:
    open_math_font("assets/math/STIXTwoMath-Regular.otf")
    var app = App(PlotAxisLabelDemo(), Rect(0, 0, 980, 720))
    app.rebuild()
    var window = MacOSWindow()
    window.open(WindowConfig("Moxi Math · Plot axis label", 980, 720))
    var renderer = MacOSRenderer()
    var graph = MacOSCanvasSceneRenderer()
    var layout = AxisPreview()
    for _ in range(3):
        pump(app, window, renderer, graph, layout)

    var canvas = app.view.bounds_for(MATH_CANVAS)
    assert_equal(external_call["moxi_math_probe_caret_inside", Int32](
        canvas.x, canvas.y, canvas.width, canvas.height
    ), 1)
    var x_initial = app.component.document(PlotAxis.X).text()
    var y_initial = app.component.document(PlotAxis.Y).text()
    assert_equal(external_call["axis_ax_notation_selected", Int32](Int32(0)), 1)
    assert_equal(external_call["axis_ax_notation_selected", Int32](Int32(1)), 0)
    expect_notation(0, x_initial)
    expect_notation(1, y_initial)

    click_control_native(app, MATH_AXIS_Y)
    pump(app, window, renderer, graph, layout)
    assert_equal(app.component.axes.editor.block_label, "Y axis")
    assert_equal(app.component.axes.editor.state.document.text(), y_initial)
    assert_equal(app.component.document(PlotAxis.X).text(), x_initial)
    assert_equal(external_call["axis_ax_notation_selected", Int32](Int32(0)), 0)
    assert_equal(external_call["axis_ax_notation_selected", Int32](Int32(1)), 1)
    native_key("2")
    pump(app, window, renderer, graph, layout)
    assert_true("2" in app.component.axes.editor.state.document.text())
    var y_edited = app.component.document(PlotAxis.Y).text()
    expect_notation(1, y_edited)

    click_control_native(app, MATH_AXIS_X)
    pump(app, window, renderer, graph, layout)
    assert_equal(app.component.axes.editor.block_label, "X axis")
    assert_equal(app.component.axes.editor.state.document.text(), x_initial)
    assert_equal(app.component.document(PlotAxis.Y).text(), y_edited)
    native_key("z")
    pump(app, window, renderer, graph, layout)
    assert_true("z" in app.component.axes.editor.state.document.text())
    native_key("z", MOD_COMMAND)
    pump(app, window, renderer, graph, layout)
    assert_equal(app.component.axes.editor.state.document.text(), x_initial)
    assert_equal(app.component.document(PlotAxis.Y).text(), y_edited)
    expect_notation(0, x_initial)
    expect_notation(1, y_edited)

    var mode_id = MATH_COMMAND_BASE + MathCommand.TEXT.value
    click_control_native(app, mode_id)
    pump(app, window, renderer, graph, layout)
    assert_true(app.component.axes.editor.state.text_mode)
    var before_source = app.component.axes.editor.state.document.text()
    native_key("w", 0, 1)
    pump(app, window, renderer, graph, layout)
    assert_true(app.component.axes.editor.state.document.text() != before_source)
    assert_equal(external_call["moxi_math_probe_select_source_and_blur",Int32](Int32(0), Int32(1)),1)
    click_control_native(app, MATH_AXIS_Y)
    pump(app, window, renderer, graph, layout)
    click_control_native(app, MATH_AXIS_X)
    pump(app, window, renderer, graph, layout)
    assert_true(app.component.axes.editor.state.text_mode)
    assert_true(app.component.axes.editor.state.focused)
    assert_equal(app.component.axes.editor.state.source.selection_start(),0)
    assert_equal(app.component.axes.editor.state.source.selection_end(),1)
    native_key("v", 0, 1)
    click_control_native(app, MATH_AXIS_Y)
    pump(app, window, renderer, graph, layout)
    assert_true("v" in app.component.document(PlotAxis.X).text())
    assert_equal(app.component.document(PlotAxis.Y).text(), y_edited)
    click_control_native(app, MATH_AXIS_X)
    pump(app, window, renderer, graph, layout)

    click_control_native(app, mode_id)
    pump(app, window, renderer, graph, layout)
    assert_true(not app.component.axes.editor.state.text_mode)
    click_control_native(app, MATH_CANVAS)
    pump(app, window, renderer, graph, layout)
    expect_notation(0, app.component.document(PlotAxis.X).text())

    expect_notation(1, y_edited)
    # Resizing the live window must leave both open panels and the chart in reach.
    var saved_x = app.component.document(PlotAxis.X).text()
    click_control_native(app, mode_id)
    pump(app, window, renderer, graph, layout)
    click_control_native(app, MathToolPanel.INSERT.id)
    pump(app, window, renderer, graph, layout)
    assert_equal(external_call["moxi_math_probe_resize", Int32](Float32(390), Float32(540)), 1)
    pump(app, window, renderer, graph, layout)
    var chart = app.view.bounds_for(MATH_PLOT_PREVIEW)
    assert_true(chart.width > 0 and chart.y + chart.height <= 540)
    var compact_plot = _preview_plot(chart, layout)
    assert_true(compact_plot.plot_area.height >= 5 * 14)  # Six legible numeric ticks.
    assert_true(compact_plot.plot_area.width > 120)
    assert_true(app.component.axes.editor.state.text_mode)
    assert_equal(app.component.axes.editor.panel.id, MathToolPanel.INSERT.id)
    assert_equal(app.component.document(PlotAxis.X).text(), saved_x)
    assert_equal(app.component.document(PlotAxis.Y).text(), y_edited)
    click_control_native(app, mode_id)
    pump(app, window, renderer, graph, layout)

    # Matching node IDs, offsets and revisions in different documents must still reveal the caret.
    var long_label = "abcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyz"
    app.component.axes.editor.state = MathEditorState(long_label)
    app.component.axes.inactive = MathEditorState(long_label)
    app.component.axes.editor.state.set_caret(app.component.axes.editor.state.edge_position(True), False)
    app.component.axes.inactive.set_caret(app.component.axes.inactive.edge_position(True), False)
    app.rebuild()
    pump(app, window, renderer, graph, layout)
    assert_true(app.component.axes.editor.scroll_x > 0)
    click_control_native(app, MATH_AXIS_Y)
    pump(app, window, renderer, graph, layout)
    assert_true(app.component.axes.editor.scroll_x > 0)
    window.close()
    close_math_font()
    print("PASS native plot axis switching, independent undo, source typing, and AX notation")
