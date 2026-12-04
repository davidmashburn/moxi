"""Plot axis label demo: native math editing with a live plot preview. No Python."""
from std.ffi import external_call
from std.sys import argv
from moxi import App, Color, Rect, Scene, WindowConfig, Event, ColumnView
from moxi.component import Component
from moxi.geometry import Point
from moxi.event import NONE_KIND, KEY_DOWN_KIND, TEXT_INPUT_KIND, CLICK_KIND, MOD_COMMAND
from moxi.macos import MacOSRenderer, MacOSWindow, MacOSCanvasSceneRenderer
from moxi_plot import Plot, PlotDataTable, PlotSpec, plot_from_spec
from moxi_math.input import poll_math_event
from moxi_math import MathEditor, MathEditorState, open_math_font, close_math_font
from moxi_math.editor import MathCommand
from moxi_math.model import MathDocument
from moxi_math.layout import MathLayout, MathSnapshot
from moxi_math.view import (
    MATH_CANVAS,
    MATH_SOURCE,
    MATH_COMMAND_BASE,
    MathToolPanel,
    draw_math_readonly,
)
from moxi.style import default_surface_style, default_label_style, default_text_input_style
from std.testing import assert_true

comptime MATH_PLOT_PREVIEW = 503
comptime MATH_AXIS_X = 2105
comptime MATH_AXIS_Y = 2106

comptime X_LABEL_ZOOM: Float32 = 0.85
comptime Y_LABEL_ZOOM: Float32 = 0.75


@fieldwise_init
struct PlotAxis(ImplicitlyCopyable):
    var value: Int
    comptime X = Self(0)
    comptime Y = Self(1)

    def __eq__(self, other: Self) -> Bool:
        return self.value == other.value


struct PlotAxisLabelDemo(Component):
    """Demo host: X/Y axis notation, toolbar, plot preview slot, and label overlays."""
    var editor: MathEditor
    var active: PlotAxis
    var inactive: MathEditorState

    def __init__(out self) raises:
        self.active = PlotAxis.X
        self.inactive = MathEditorState("scripts(t, i, ?, ?, ?)")
        self.editor = MathEditor("x")
        self.editor.title = "Plot axis label"
        self.editor.block_label = "X axis"
        self.editor.panel = MathToolPanel.CLOSED
        self.editor.workbench_controls = False

    def __init__(out self, *, copy: Self):
        self.editor = copy.editor
        self.active = copy.active
        self.inactive = copy.inactive

    def document(self, axis: PlotAxis) -> ref[origin_of(self.editor.state.document, self.inactive.document)] MathDocument:
        if self.active == axis:
            return self.editor.state.document
        return self.inactive.document

    def select_axis(mut self, axis: PlotAxis):
        if self.active == axis:
            return
        self.editor.sync_source_selection()
        var previous = self.editor.state^
        self.editor.state = self.inactive^
        self.inactive = previous^
        self.active = axis
        self.editor.block_label = "X axis" if axis == PlotAxis.X else "Y axis"
        self.editor.scroll_x = 0
        self.editor.last_caret_id = -1  # The two documents can reuse caret IDs and revisions.
        self.editor.preferred_x = -1
        self.editor.delete_hold.stop()

    def route(mut self, event: Event) raises -> Bool:
        return self.editor.route(event)

    def build(self, bounds: Rect) -> ColumnView:
        var view = ColumnView(bounds, 18, 6)
        view.set_surface_style(default_surface_style())
        var heading = default_label_style()
        heading.font_size = 26
        var small = default_label_style()
        small.font_size = 14
        view.add_label_styled(1, self.editor.title, 36, heading)
        var compact = bounds.width < 560
        var toolbar = view.add_grid(2, 74, 2, 0, 6) if compact else view.add_row(2, 0, 36, 0, 6)
        view.add_button_to(toolbar, MATH_AXIS_X, "✓ X axis" if self.active == PlotAxis.X else "X axis", 34)
        view.set_selected(MATH_AXIS_X, self.active == PlotAxis.X)
        view.set_accessibility_label(MATH_AXIS_X, "X axis notation")
        view.set_accessibility_value(MATH_AXIS_X, self.document(PlotAxis.X).text())
        view.add_button_to(toolbar, MATH_AXIS_Y, "✓ Y axis" if self.active == PlotAxis.Y else "Y axis", 34)
        view.set_selected(MATH_AXIS_Y, self.active == PlotAxis.Y)
        view.set_accessibility_label(MATH_AXIS_Y, "Y axis notation")
        view.set_accessibility_value(MATH_AXIS_Y, self.document(PlotAxis.Y).text())
        view.add_button_to(toolbar, MathToolPanel.INSERT.id, "Insert", 34)
        view.set_expanded(MathToolPanel.INSERT.id, self.editor.panel.id == MathToolPanel.INSERT.id)
        view.set_selected(MathToolPanel.INSERT.id, self.editor.panel.id == MathToolPanel.INSERT.id)
        view.set_accessibility_label(MathToolPanel.INSERT.id, "Insert structures")
        var mode_id = MATH_COMMAND_BASE + MathCommand.TEXT.value
        view.add_button_to(toolbar, mode_id, "Edit in 2D" if self.editor.state.text_mode else "Edit as text", 34)
        view.set_accessibility_label(mode_id, "Toggle text or 2D editing")
        var panel_height: Float32 = 0
        if self.editor.panel.id == MathToolPanel.INSERT.id:
            var commands: List[MathCommand] = [
                MathCommand.FRACTION,
                MathCommand.ROOT,
                MathCommand.SUPER,
                MathCommand.SUB,
            ]
            var labels: List[String] = ["Fraction", "Root", "Superscript", "Subscript"]
            var cols = 2 if compact else 4
            panel_height = Float32(((len(commands) + cols - 1) // cols) * 38)
            var grid = view.add_grid(3, panel_height - 6, cols, 0, 6)
            for i in range(len(commands)):
                view.add_button_to(
                    grid,
                    MATH_COMMAND_BASE + commands[i].value,
                    labels[i] + " " + self.editor.keymap.hint(commands[i]),
                    32,
                )
        var caption = small
        caption.text = Color(0.60, 0.80, 0.98, 1.0)
        var show_captions = bounds.height >= 600
        var chrome = Float32(36 + (74 if compact else 36) + 24 + 36 + 4 * 6) + panel_height
        if show_captions:
            view.add_label_styled(
                10,
                self.editor.block_label + "   ·   " + ("Text editing" if self.editor.state.text_mode else "2D editing"),
                24,
                caption,
            )
            chrome += 24 + 22 + 2 * 6
        if self.editor.state.text_mode:
            view.add_text_input_selection(
                MATH_SOURCE,
                self.editor.state.source.text,
                38,
                default_text_input_style(),
                self.editor.state.source.cursor,
                self.editor.state.source.anchor,
            )
            view.set_accessibility_label(MATH_SOURCE, "Source notation")
            chrome += 44
        var available = max(Float32(0), bounds.height - chrome)
        var editor_height = min(available, max(Float32(56), available * Float32(0.32)))
        var plot_height = available - editor_height
        view.add_canvas(MATH_CANVAS, "", editor_height)
        if show_captions:
            view.add_label_styled(12, "Plot preview", 22, caption)
        view.add_canvas(MATH_PLOT_PREVIEW, "", plot_height)
        view.set_accessibility_label(MATH_PLOT_PREVIEW, "Sample chart preview")
        view.add_label_styled(7, self.editor.state.status, 24, small)
        view.set_clip_to_bounds()
        return view^

    def update(mut self, event: Event, view: ColumnView) -> Bool:
        if event.is_activation() and (event.target == MATH_AXIS_X or event.target == MATH_AXIS_Y):
            self.select_axis(PlotAxis.X if event.target == MATH_AXIS_X else PlotAxis.Y)
            self.editor.state.focused = True
            return True
        return self.editor.update(event, view)


def _sample_plot_data() -> PlotDataTable:
    var data = PlotDataTable()
    for index in range(11):
        _ = data.append(Float32(index), Float32((index * 5) % 6))
    return data^


struct AxisPreview:
    """Keep each axis layout warm while the other axis is being edited."""
    var x: MathLayout
    var y: MathLayout

    def __init__(out self):
        self.x = MathLayout()
        self.y = MathLayout()

    def prepare(mut self, demo: PlotAxisLabelDemo) raises:
        self.x.publish(demo.document(PlotAxis.X), 24)
        self.y.publish(demo.document(PlotAxis.Y), 24)


def _fit_label_zoom(snapshot: MathSnapshot, viewport: Rect, zoom: Float32) -> Float32:
    return min(zoom, min(viewport.width / max(Float32(1), snapshot.width),
                         viewport.height / max(Float32(1), snapshot.height)))


def _preview_plot(canvas: Rect, preview: AxisPreview) -> Plot:
    # Reserve room for the notation while keeping at least two thirds for the chart.
    var left = min(canvas.width / 3, max(Float32(64), preview.y.snapshot.width * Y_LABEL_ZOOM + 6))
    var bottom = min(canvas.height / 3, max(Float32(44), preview.x.snapshot.height * X_LABEL_ZOOM + 6))
    var bounds = Rect(canvas.x + left, canvas.y, canvas.width - left, canvas.height - bottom)
    var spec = PlotSpec("")
    _ = spec.add_line("signal", "x", "y", Color(0.25, 0.72, 1.0, 1.0))
    var plot = plot_from_spec(spec, _sample_plot_data(), bounds)
    plot.show_legend = False
    if canvas.height < 220:
        # This chart has neither a title nor a legend. Keep just the numeric tick row.
        plot.plot_area.y = bounds.y + 8
        plot.plot_area.height = max(Float32(0), bounds.height - 32)
        plot.y_scale.set_range(plot.plot_area.y + plot.plot_area.height, plot.plot_area.y)
    plot.background = Color(0.97, 0.98, 0.99, 1.0)
    plot.axis_color = Color(0.12, 0.22, 0.23, 1.0)
    plot.grid_color = Color(0.75, 0.81, 0.79, 0.45)
    return plot^


def _axis_label_viewport(canvas: Rect, plot: Plot, axis: PlotAxis) -> Rect:
    var area = plot.plot_area
    if axis == PlotAxis.X:
        var top = plot.bounds.y + plot.bounds.height
        return Rect(area.x, top, area.width, canvas.y + canvas.height - top)
    return Rect(canvas.x, area.y, plot.bounds.x - canvas.x, area.height)


def preview_scene(canvas: Rect, plot: Plot) -> Scene:
    var scene = Scene()
    scene.append_rounded_rect(0, canvas, plot.background, 12.0)
    var chart = plot.build_scene()
    for index in range(chart.count()):
        scene.append(chart.command(index))
    return scene^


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
    if app.component.editor.pending_action >= 0:
        app.component.editor.pending_action = -1
        app.rebuild()


def present_axis_editor_frame(
    mut app: App[PlotAxisLabelDemo],
    mut renderer: MacOSRenderer,
    mut graph: MacOSCanvasSceneRenderer,
    mut preview: AxisPreview,
) raises:
    if not app.needs_frame():
        return
    if app.component.editor.state.focused:
        _ = app.runtime.set_focus(MATH_SOURCE if app.component.editor.state.text_mode else -1)
    app.component.editor.prepare(app.view)
    app.render(renderer)
    var canvas = app.view.bounds_for(MATH_PLOT_PREVIEW)
    if canvas.width <= 0 or canvas.height <= 0:
        return
    preview.prepare(app.component)
    var plot = _preview_plot(canvas, preview)
    var scene = preview_scene(canvas, plot)
    graph.set_clip(canvas)
    graph.begin_scene()
    for index in range(scene.count()):
        graph.draw_scene_command(scene.command(index))
    graph.end_scene()
    var x = _axis_label_viewport(canvas, plot, PlotAxis.X)
    var y = _axis_label_viewport(canvas, plot, PlotAxis.Y)
    app.component.editor.begin_presentation()
    draw_math_readonly(preview.x.snapshot, x, _fit_label_zoom(preview.x.snapshot, x, X_LABEL_ZOOM),
                       0, "X axis label", app.component.document(PlotAxis.X).text())
    draw_math_readonly(preview.y.snapshot, y, _fit_label_zoom(preview.y.snapshot, y, Y_LABEL_ZOOM),
                       0, "Y axis label", app.component.document(PlotAxis.Y).text())
    app.component.editor.end_presentation()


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
        type_text(app.component.editor, "2")
        return True
    if step == 2:
        click_control(app, MATH_AXIS_X)
        key(app.component.editor, 97, MOD_COMMAND)
        key(app.component.editor, 47, MOD_COMMAND)
        type_text(app.component.editor, "n")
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
        assert_true(demo.active == PlotAxis.X)
        assert_true(demo.document(PlotAxis.X).text() == "x")
        assert_true(demo.document(PlotAxis.Y).text() == "scripts(t, i, ?, ?, ?)")
        var app = App(PlotAxisLabelDemo(), Rect(0, 0, 980, 720))
        app.rebuild()
        click_control(app, MATH_AXIS_Y)
        type_text(app.component.editor, "2")
        assert_true("2" in app.component.document(PlotAxis.Y).text())

        click_control(app, MATH_AXIS_X)
        type_text(app.component.editor, "z")
        key(app.component.editor, 122, MOD_COMMAND)
        assert_true(app.component.editor.state.document.text() == "x")
        assert_true("2" in app.component.document(PlotAxis.Y).text())

        click_control(app, MathToolPanel.INSERT.id)
        click_control(app, MATH_COMMAND_BASE + MathCommand.FRACTION.value)
        assert_true("frac" in app.component.editor.state.document.text())

        var preview = AxisPreview()
        app.component.editor.state = MathEditorState("frac(distance, frac(time, 2))")
        app.component.inactive = MathEditorState("frac(scripts(velocity, i, 2, ?, ?), elapsed)")
        preview.prepare(app.component)
        for width in [520, 980]:
            var sized_app = App(PlotAxisLabelDemo(), Rect(0, 0, Float32(width), 720))
            sized_app.rebuild()
            var canvas = sized_app.view.bounds_for(MATH_PLOT_PREVIEW)
            var plot = _preview_plot(canvas, preview)
            var x = _axis_label_viewport(canvas, plot, PlotAxis.X)
            var y = _axis_label_viewport(canvas, plot, PlotAxis.Y)
            assert_true(plot.plot_area.width > 120 and plot.plot_area.height > 80)
            assert_true(y.x + y.width <= plot.bounds.x and x.y >= plot.plot_area.y + plot.plot_area.height)
            var x_scale = _fit_label_zoom(preview.x.snapshot, x, X_LABEL_ZOOM)
            var y_scale = _fit_label_zoom(preview.y.snapshot, y, Y_LABEL_ZOOM)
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
