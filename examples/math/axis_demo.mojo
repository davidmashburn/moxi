"""Plot axis label demo: native math editing with a live plot preview. No Python."""
from std.ffi import external_call
from std.sys import argv
from moxi import App, Color, Rect, Scene, WindowConfig, Event
from moxi_math.view import MATH_PLOT_PREVIEW, MATH_SOURCE
from moxi.event import NONE_KIND, KEY_DOWN_KIND, TEXT_INPUT_KIND, MOD_COMMAND
from moxi.macos import MacOSRenderer, MacOSWindow, MacOSCanvasSceneRenderer
from moxi_plot import Plot, PlotDataTable, PlotSpec, plot_from_spec
from moxi_math.input import poll_math_event
from moxi_math import MathEditor, open_math_font, close_math_font
from std.testing import assert_true
from moxi_math.layout import MathLayout


def _sample_plot_data() -> PlotDataTable:
    var data = PlotDataTable()
    for index in range(12):
        _ = data.append(Float32(index), 0.5 + Float32((index * 7) % 5) * 0.35)
    return data^


def _preview_plot(bounds: Rect) -> Plot:
    var spec = PlotSpec("")
    _ = spec.add_line("signal", "x", "y", Color(0.25, 0.72, 1.0, 1.0))
    # Reserve space outside the numeric ticks for two-dimensional labels.
    var inset = Rect(bounds.x + 64, bounds.y, max(Float32(0), bounds.width - 64), max(Float32(0), bounds.height - 44))
    var plot = plot_from_spec(spec, _sample_plot_data(), inset)
    plot.bounds = bounds
    plot.show_legend = False
    plot.background = Color(0.97, 0.98, 0.99, 1.0)
    plot.axis_color = Color(0.12, 0.22, 0.23, 1.0)
    plot.grid_color = Color(0.75, 0.81, 0.79, 0.45)
    return plot^


def preview_scene(bounds: Rect) -> Scene:
    return _preview_plot(bounds).build_scene()


def _axis_label_viewport(plot: Plot, axis: Int) -> Rect:
    var area = plot.plot_area
    if axis == 0:
        var top = area.y + area.height + 24
        return Rect(area.x, top, area.width, plot.bounds.y + plot.bounds.height - top)
    return Rect(plot.bounds.x, area.y, 64, area.height)


def present_axis_editor_frame(
    mut app: App[MathEditor],
    mut renderer: MacOSRenderer,
    mut graph: MacOSCanvasSceneRenderer,
    mut label_layout: MathLayout,
) raises:
    if not app.needs_frame():
        return
    if app.component.state.focused:
        _ = app.runtime.set_focus(MATH_SOURCE if app.component.state.text_mode else -1)
    app.component.prepare(app.view)
    app.render(renderer)
    var plot_bounds = app.view.bounds_for(MATH_PLOT_PREVIEW)
    if plot_bounds.width <= 0 or plot_bounds.height <= 0:
        return
    var plot = _preview_plot(plot_bounds)
    var scene = plot.build_scene()
    graph.set_clip(plot_bounds)
    graph.begin_scene()
    for index in range(scene.count()):
        graph.draw_scene_command(scene.command(index))
    graph.end_scene()
    app.component.stash_axis_labels()
    label_layout.publish(app.component.axis_state(0).document, 24)
    var x_snapshot = label_layout.snapshot
    label_layout.publish(app.component.axis_state(1).document, 24)
    var y_snapshot = label_layout.snapshot
    app.component.present_axis_labels(
        x_snapshot,
        _axis_label_viewport(plot, 0),
        y_snapshot,
        _axis_label_viewport(plot, 1),
    )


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
    mut app: App[MathEditor],
    step: Int,
) raises -> Bool:
    if step == 0:
        return True
    if step == 1:
        app.component.select_axis(1)
        type_text(app.component, "2")
        return True
    if step == 2:
        app.component.select_axis(0)
        key(app.component, 47, MOD_COMMAND)
        type_text(app.component, "n")
        return True
    return False


def capture_path(directory: String, step: Int) -> String:
    if step < 10:
        return directory + "/0" + String(step) + ".png"
    return directory + "/" + String(step) + ".png"


def self_test() raises:
    open_math_font("assets/math/STIXTwoMath-Regular.otf")
    try:
        var editor = MathEditor()
        editor.configure_axis_editor()
        assert_true(editor.axis_editor)
        assert_true(editor.active_axis == 0)
        assert_true(editor.axis_state(0).document.text() == "x")
        assert_true(editor.axis_state(1).document.text() == "scripts(t, i, ?, ?, ?)")
        assert_true(preview_scene(Rect(0, 0, 400, 300)).count() > 0)
        var narrow = App(MathEditor(), Rect(0, 0, 520, 720))
        narrow.component.configure_axis_editor()
        narrow.rebuild()
        assert_true(narrow.view.bounds_for(MATH_PLOT_PREVIEW).height > Float32(140))
        assert_true(narrow.view.bounds_for(MATH_PLOT_PREVIEW).width > Float32(400))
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
        var app = App(MathEditor(), Rect(0, 0, window_width, window_height))
        app.component.configure_axis_editor()
        app.rebuild()
        var window = MacOSWindow()
        var renderer = MacOSRenderer()
        var graph = MacOSCanvasSceneRenderer()
        var label_layout = MathLayout()
        window.open(WindowConfig("Moxi Math · Plot axis label", window_width, window_height))
        var step = 0
        var capture_frame = -1
        var frame = 0
        while window.is_open():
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
            if app.component.pending_action >= 0:
                app.component.pending_action = -1
                app.rebuild()
            if capture_dir != "" and capture_frame < 0 and frame % 25 == 0:
                if replay_capture(app, step):
                    capture_frame = frame + 3
                app.rebuild()
            present_axis_editor_frame(app, renderer, graph, label_layout)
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
