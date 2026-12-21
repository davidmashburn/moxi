"""Plot axis label demo: native math editing with a live plot preview. No Python."""
from std.ffi import external_call
from std.sys import argv
from moxi import App, Color, Rect, WindowConfig, Event, ColumnView
from moxi_plot import Plot
from moxi.component import Component
from moxi.geometry import Point
from moxi.event import NONE_KIND, KEY_DOWN_KIND, TEXT_INPUT_KIND, CLICK_KIND, MOD_COMMAND
from moxi.macos import MacOSRenderer, MacOSWindow, MacOSCanvasSceneRenderer
from moxi_math.input import poll_math_event
from moxi_math import MathEditor, MathEditorState, open_math_font, close_math_font
from moxi_math.editor import MathCommand
from moxi_math.model import MathDocument
from moxi_math.view import MATH_CANVAS, MATH_SOURCE, MATH_COMMAND_BASE, MathToolPanel
from std.testing import assert_true
from moxi_demo.plot_axis_lesson import (
    PLOT_AXIS_PLOT_CANVAS,
    PLOT_AXIS_X,
    PLOT_AXIS_Y,
    X_LABEL_ZOOM,
    Y_LABEL_ZOOM,
    AxisPreview,
    PlotAxis,
    PlotAxisEditors,
    axis_label_viewport,
    build_plot_axis_column,
    fit_label_zoom,
    paint_axis_labels,
    plot_axis_update,
    preview_plot,
    preview_scene,
)

comptime MATH_PLOT_PREVIEW = PLOT_AXIS_PLOT_CANVAS
comptime MATH_AXIS_X = PLOT_AXIS_X
comptime MATH_AXIS_Y = PLOT_AXIS_Y


struct PlotAxisLabelDemo(Component):
    """Desktop host: X/Y axis notation, toolbar, plot preview slot, and label overlays."""
    var axes: PlotAxisEditors

    def __init__(out self) raises:
        self.axes = PlotAxisEditors()

    def __init__(out self, *, copy: Self):
        self.axes = PlotAxisEditors(copy=copy.axes)

    def document(self, axis: PlotAxis) -> ref[origin_of(self.axes.editor.state.document, self.axes.inactive.document)] MathDocument:
        return self.axes.document(axis)

    def select_axis(mut self, axis: PlotAxis):
        self.axes.select_axis(axis)

    def route(mut self, event: Event) raises -> Bool:
        return self.axes.editor.route(event)

    def build(self, bounds: Rect) -> ColumnView:
        return build_plot_axis_column(self.axes, bounds)

    def update(mut self, event: Event, view: ColumnView) -> Bool:
        return plot_axis_update(self.axes, event, view)


def _preview_plot(canvas: Rect, preview: AxisPreview) -> Plot:
    """Backward-compatible name for native axis tests."""
    return preview_plot(canvas, preview)


def pump_axis_events(mut app: App[PlotAxisLabelDemo], mut window: MacOSWindow) raises:
    window.pump()
    var math_event = poll_math_event()
    while math_event.kind != NONE_KIND:
        if app.component.route(math_event):
            app.rebuild()
        math_event = poll_math_event()
    var event = window.poll_event()
    while event.kind != NONE_KIND:
        if app.component.route(event):
            app.rebuild()
        else:
            _ = app.dispatch(event)
        event = window.poll_event()
    if app.component.axes.editor.pending_action >= 0:
        app.component.axes.editor.pending_action = -1
        app.rebuild()


def present_axis_editor_frame(
    mut app: App[PlotAxisLabelDemo],
    mut renderer: MacOSRenderer,
    mut graph: MacOSCanvasSceneRenderer,
    mut preview: AxisPreview,
) raises:
    if not app.needs_frame():
        return
    if app.component.axes.editor.state.focused:
        _ = app.runtime.set_focus(
            MATH_SOURCE if app.component.axes.editor.state.text_mode else -1
        )
    app.component.axes.editor.prepare(app.view)
    app.render(renderer)
    var canvas = app.view.bounds_for(MATH_PLOT_PREVIEW)
    if canvas.width <= 0 or canvas.height <= 0:
        return
    preview.prepare(
        app.component.axes.editor, app.component.axes.active, app.component.axes.inactive
    )
    var plot = preview_plot(canvas, preview)
    var scene = preview_scene(canvas, plot)
    graph.set_clip(canvas)
    graph.begin_scene()
    for index in range(scene.count()):
        graph.draw_scene_command(scene.command(index))
    graph.end_scene()
    app.component.axes.editor.begin_presentation()
    paint_axis_labels(
        preview,
        canvas,
        app.component.axes.editor,
        app.component.axes.active,
        app.component.axes.inactive,
    )
    app.component.axes.editor.end_presentation()


def click_control(mut app: App[PlotAxisLabelDemo], id: Int) raises:
    var bounds = app.view.bounds_for(id)
    assert_true(bounds.width > 0 and bounds.height > 0)
    var event = Event()
    event.kind = CLICK_KIND
    event.position = Point(bounds.x + bounds.width / 2, bounds.y + bounds.height / 2)
    assert_true(app.dispatch(event))


def key(mut editor: MathEditor, code: Int, modifiers: Int = 0) raises:
    var event = Event()
    event.kind = KEY_DOWN_KIND
    event.key = code
    event.modifiers = modifiers
    if not editor.route(event):
        raise Error("Editor did not handle replay input")


def type_text(mut editor: MathEditor, text: String) raises:
    var event = Event()
    event.kind = TEXT_INPUT_KIND
    event.text = text
    if not editor.route(event):
        raise Error("Editor did not handle replay input")


def replay_capture(
    mut app: App[PlotAxisLabelDemo],
    step: Int,
) raises -> Bool:
    if step == 0:
        return True
    if step == 1:
        click_control(app, MATH_AXIS_Y)
        type_text(app.component.axes.editor, "2")
        return True
    if step == 2:
        click_control(app, MATH_AXIS_X)
        key(app.component.axes.editor, 97, MOD_COMMAND)
        key(app.component.axes.editor, 47, MOD_COMMAND)
        type_text(app.component.axes.editor, "n")
        return True
    return False


def capture_path(directory: String, step: Int) -> String:
    if step < 10:
        return directory + "/0" + String(step) + ".png"
    return directory + "/" + String(step) + ".png"


def self_test() raises:
    open_math_font("assets/math/STIXTwoMath-Regular.otf")
    try:
        var demo = PlotAxisLabelDemo()
        assert_true(demo.axes.active == PlotAxis.X)
        assert_true(demo.document(PlotAxis.X).text() == "x")
        assert_true(demo.document(PlotAxis.Y).text() == "scripts(t, i, ?, ?, ?)")
        var app = App(PlotAxisLabelDemo(), Rect(0, 0, 980, 720))
        app.rebuild()
        click_control(app, MATH_AXIS_Y)
        type_text(app.component.axes.editor, "2")
        assert_true("2" in app.component.document(PlotAxis.Y).text())

        click_control(app, MATH_AXIS_X)
        type_text(app.component.axes.editor, "z")
        key(app.component.axes.editor, 122, MOD_COMMAND)
        assert_true(app.component.axes.editor.state.document.text() == "x")
        assert_true("2" in app.component.document(PlotAxis.Y).text())

        click_control(app, MathToolPanel.INSERT.id)
        click_control(app, MATH_COMMAND_BASE + MathCommand.FRACTION.value)
        assert_true("frac" in app.component.axes.editor.state.document.text())

        var preview = AxisPreview()
        app.component.axes.editor.state = MathEditorState("frac(distance, frac(time, 2))")
        app.component.axes.inactive = MathEditorState("frac(scripts(velocity, i, 2, ?, ?), elapsed)")
        preview.prepare(app.component.axes.editor, app.component.axes.active, app.component.axes.inactive)
        for width in [520, 980]:
            var sized_app = App(PlotAxisLabelDemo(), Rect(0, 0, Float32(width), 720))
            sized_app.rebuild()
            var canvas = sized_app.view.bounds_for(MATH_PLOT_PREVIEW)
            var plot = preview_plot(canvas, preview)
            var x = axis_label_viewport(canvas, plot, PlotAxis.X)
            var y = axis_label_viewport(canvas, plot, PlotAxis.Y)
            assert_true(plot.plot_area.width > 120 and plot.plot_area.height > 80)
            assert_true(y.x + y.width <= plot.bounds.x and x.y >= plot.plot_area.y + plot.plot_area.height)
            var x_scale = fit_label_zoom(preview.x.snapshot, x, X_LABEL_ZOOM)
            var y_scale = fit_label_zoom(preview.y.snapshot, y, Y_LABEL_ZOOM)
            assert_true(preview.x.snapshot.width * x_scale <= x.width + 0.01)
            assert_true(preview.x.snapshot.height * x_scale <= x.height + 0.01)
            assert_true(preview.y.snapshot.width * y_scale <= y.width + 0.01)
            assert_true(preview.y.snapshot.height * y_scale <= y.height + 0.01)
        print("PASS plot axis demo self-test")
    finally:
        close_math_font()


def main() raises:
    var args = argv()
    if len(args) >= 2 and String(args[1]) == "--self-test":
        self_test()
        return
    var capture_dir = ""
    var window_width = Float32(980)
    var window_height = Float32(720)
    var narrow_capture = False
    if len(args) >= 3 and String(args[1]) == "--capture":
        capture_dir = String(args[2])
        if len(args) >= 4 and String(args[3]) == "narrow":
            window_width = Float32(520)
            narrow_capture = True
    open_math_font("assets/math/STIXTwoMath-Regular.otf")
    try:
        var app = App(PlotAxisLabelDemo(), Rect(0, 0, window_width, window_height))
        app.rebuild()
        var window = MacOSWindow()
        var renderer = MacOSRenderer()
        var graph = MacOSCanvasSceneRenderer()
        var preview = AxisPreview()
        window.open(WindowConfig("Moxi Math · Plot axis label", window_width, window_height))
        var step = 0
        var capture_frame = -1
        var frame = 0
        while window.is_open():
            pump_axis_events(app, window)
            if capture_dir != "" and capture_frame < 0 and frame % 25 == 0:
                if replay_capture(app, step):
                    capture_frame = frame + 3
                app.rebuild()
            present_axis_editor_frame(app, renderer, graph, preview)
            if capture_dir != "" and frame == capture_frame:
                var path = capture_path(capture_dir, step + 1)
                var ptr = path.as_c_string_span()
                if external_call["moxi_math_capture", Int32](ptr.ptr()) == 0:
                    raise Error("Live native capture failed")
                step += 1
                capture_frame = -1
                if step >= 3:
                    if narrow_capture:
                        print("PASS 3 plot-axis narrow capture states")
                    else:
                        print("PASS 3 plot-axis capture states")
                    break
            frame += 1
            _ = external_call["usleep", Int32](UInt32(16000))
    finally:
        close_math_font()