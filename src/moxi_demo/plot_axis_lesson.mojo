"""Shared plot-axis label lesson: math documents, layout, and plot preview geometry."""

from moxi import Color, ColumnView, Rect, Scene
from moxi_plot import Plot, PlotDataTable, PlotSpec, plot_from_spec
from moxi.event import Event, POINTER_CANCEL_KIND, POINTER_DOWN_KIND, POINTER_MOVE_KIND, POINTER_UP_KIND
from moxi_math import MathEditor, MathEditorState
from moxi_math.editor import MathCommand
from moxi_math.model import MathDocument
from moxi_math.view import MATH_COMMAND_BASE, MATH_SOURCE, MathToolPanel, draw_math_readonly
from moxi_math.layout import MathLayout, MathSnapshot
from moxi.style import default_label_style, default_surface_style, default_text_input_style


comptime PLOT_AXIS_MATH_CANVAS = 500
comptime PLOT_AXIS_PLOT_CANVAS = 503
comptime PLOT_AXIS_X = 2105
comptime PLOT_AXIS_Y = 2106

comptime X_LABEL_ZOOM: Float32 = 0.85
comptime Y_LABEL_ZOOM: Float32 = 0.75


@fieldwise_init
struct PlotAxis(ImplicitlyCopyable):
    var value: Int
    comptime X = Self(0)
    comptime Y = Self(1)

    def __eq__(self, other: Self) -> Bool:
        return self.value == other.value


struct PlotAxisEditors:
    """Dual math documents with the same defaults as the desktop axis demo."""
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

    def __copy__(out self, existing: Self):
        self.editor = MathEditor(copy=existing.editor)
        self.active = existing.active
        self.inactive = existing.inactive

    def document(
        self, axis: PlotAxis
    ) -> ref[origin_of(self.editor.state.document, self.inactive.document)] MathDocument:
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
        self.editor.last_caret_id = -1
        self.editor.preferred_x = -1
        self.editor.delete_hold.stop()


def build_plot_axis_column(axes: PlotAxisEditors, bounds: Rect) -> ColumnView:
    """Desktop and hosted formula editor share one plot-axis toolbar and layout."""
    var active = axes.active
    var view = ColumnView(bounds, 18, 6)
    view.set_surface_style(default_surface_style())
    var heading = default_label_style()
    heading.font_size = 26
    var small = default_label_style()
    small.font_size = 14
    view.add_label_styled(1, axes.editor.title, 36, heading)
    var compact = bounds.width < 560
    var toolbar = view.add_grid(2, 74, 2, 0, 6) if compact else view.add_row(2, 0, 36, 0, 6)
    view.add_button_to(toolbar, PLOT_AXIS_X, "X axis", 34)
    view.set_selected(PLOT_AXIS_X, active == PlotAxis.X)
    view.set_accessibility_label(PLOT_AXIS_X, "X axis notation")
    view.set_accessibility_value(PLOT_AXIS_X, axes.document(PlotAxis.X).text())
    view.add_button_to(toolbar, PLOT_AXIS_Y, "Y axis", 34)
    view.set_selected(PLOT_AXIS_Y, active == PlotAxis.Y)
    view.set_accessibility_label(PLOT_AXIS_Y, "Y axis notation")
    view.set_accessibility_value(PLOT_AXIS_Y, axes.document(PlotAxis.Y).text())
    view.add_button_to(toolbar, MathToolPanel.INSERT.id, "Insert", 34)
    view.set_expanded(MathToolPanel.INSERT.id, axes.editor.panel.id == MathToolPanel.INSERT.id)
    view.set_selected(MathToolPanel.INSERT.id, axes.editor.panel.id == MathToolPanel.INSERT.id)
    view.set_accessibility_label(MathToolPanel.INSERT.id, "Insert structures")
    var mode_id = MATH_COMMAND_BASE + MathCommand.TEXT.value
    view.add_button_to(
        toolbar,
        mode_id,
        "Edit in 2D" if axes.editor.state.text_mode else "Edit as text",
        34,
    )
    view.set_accessibility_label(mode_id, "Toggle text or 2D editing")
    var panel_height: Float32 = 0
    if axes.editor.panel.id == MathToolPanel.INSERT.id:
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
                labels[i] + " " + axes.editor.keymap.hint(commands[i]),
                32,
            )
    var caption = small
    caption.text = Color(0.60, 0.80, 0.98, 1.0)
    var show_captions = bounds.height >= 600
    var chrome = Float32(36 + (74 if compact else 36) + 24 + 36 + 4 * 6) + panel_height
    if show_captions:
        view.add_label_styled(
            10,
            axes.editor.block_label + "   ·   " + ("Text editing" if axes.editor.state.text_mode else "2D editing"),
            24,
            caption,
        )
        chrome += 24 + 22 + 2 * 6
    if axes.editor.state.text_mode:
        view.add_text_input_selection(
            MATH_SOURCE,
            axes.editor.state.source.text,
            38,
            default_text_input_style(),
            axes.editor.state.source.cursor,
            axes.editor.state.source.anchor,
        )
        view.set_accessibility_label(MATH_SOURCE, "Source notation")
        chrome += 44
    var available = max(Float32(0), bounds.height - chrome)
    var editor_height = min(available, max(Float32(56), available * Float32(0.32)))
    var plot_height = available - editor_height
    var math_canvas_fill = Color(0.99, 0.99, 1.0, 1.0)
    view.add_canvas(PLOT_AXIS_MATH_CANVAS, "", editor_height)
    view.set_style(
        PLOT_AXIS_MATH_CANVAS,
        default_surface_style().with_fill(math_canvas_fill),
    )
    if show_captions:
        view.add_label_styled(12, "Plot preview", 22, caption)
    view.add_canvas(PLOT_AXIS_PLOT_CANVAS, "", plot_height)
    view.set_accessibility_label(PLOT_AXIS_PLOT_CANVAS, "Sample chart preview")
    view.add_label_styled(7, axes.editor.state.status, 24, small)
    view.set_clip_to_bounds()
    view.layout()
    return view^


def plot_axis_update(mut axes: PlotAxisEditors, event: Event, view: ColumnView) -> Bool:
    if event.kind == POINTER_DOWN_KIND or event.kind == POINTER_MOVE_KIND or event.kind == POINTER_UP_KIND or event.kind == POINTER_CANCEL_KIND:
        axes.editor.viewport = view.bounds_for(PLOT_AXIS_MATH_CANVAS)
        try:
            axes.editor.prepare(view)
            if axes.editor.route(event):
                return True
        except e:
            _ = e
    if event.is_activation() and (event.target == PLOT_AXIS_X or event.target == PLOT_AXIS_Y):
        axes.select_axis(PlotAxis.X if event.target == PLOT_AXIS_X else PlotAxis.Y)
        axes.editor.state.focused = True
        return True
    return axes.editor.update(event, view)


struct AxisPreview:
    var x: MathLayout
    var y: MathLayout

    def __init__(out self):
        self.x = MathLayout()
        self.y = MathLayout()

    def prepare(mut self, editor: MathEditor, active: PlotAxis, inactive: MathEditorState) raises:
        self.x.publish(_axis_document(editor, active, inactive, PlotAxis.X), 24)
        self.y.publish(_axis_document(editor, active, inactive, PlotAxis.Y), 24)


def _axis_document(
    editor: MathEditor,
    active: PlotAxis,
    inactive: MathEditorState,
    axis: PlotAxis,
) -> MathDocument:
    if active == axis:
        return editor.state.document
    return inactive.document


def sample_plot_data() -> PlotDataTable:
    var data = PlotDataTable()
    for index in range(11):
        _ = data.append(Float32(index), Float32((index * 5) % 6))
    return data^


def fit_label_zoom(snapshot: MathSnapshot, viewport: Rect, zoom: Float32) -> Float32:
    return min(
        zoom,
        min(
            viewport.width / max(Float32(1), snapshot.width),
            viewport.height / max(Float32(1), snapshot.height),
        ),
    )


def preview_plot(canvas: Rect, preview: AxisPreview) -> Plot:
    var left = min(
        canvas.width / 3,
        max(Float32(64), preview.y.snapshot.width * Y_LABEL_ZOOM + 6),
    )
    var bottom = min(
        canvas.height / 3,
        max(Float32(44), preview.x.snapshot.height * X_LABEL_ZOOM + 6),
    )
    var bounds = Rect(canvas.x + left, canvas.y, canvas.width - left, canvas.height - bottom)
    var spec = PlotSpec("")
    _ = spec.add_line("signal", "x", "y", Color(0.25, 0.72, 1.0, 1.0))
    var plot = plot_from_spec(spec, sample_plot_data(), bounds)
    plot.show_legend = False
    if canvas.height < 220:
        plot.plot_area.y = bounds.y + 8
        plot.plot_area.height = max(Float32(0), bounds.height - 32)
        plot.y_scale.set_range(plot.plot_area.y + plot.plot_area.height, plot.plot_area.y)
    plot.background = Color(0.97, 0.98, 0.99, 1.0)
    plot.axis_color = Color(0.12, 0.22, 0.23, 1.0)
    plot.grid_color = Color(0.75, 0.81, 0.79, 0.45)
    return plot^


def axis_label_viewport(canvas: Rect, plot: Plot, axis: PlotAxis) -> Rect:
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


def paint_axis_labels(
    preview: AxisPreview,
    canvas: Rect,
    editor: MathEditor,
    active: PlotAxis,
    inactive: MathEditorState,
):
    """Read-only axis notation in plot margin slots (native glyph replay)."""
    var plot = preview_plot(canvas, preview)
    var x = axis_label_viewport(canvas, plot, PlotAxis.X)
    var y = axis_label_viewport(canvas, plot, PlotAxis.Y)
    draw_math_readonly(
        preview.x.snapshot,
        x,
        fit_label_zoom(preview.x.snapshot, x, X_LABEL_ZOOM),
        0,
        "X axis label",
        _axis_document(editor, active, inactive, PlotAxis.X).text(),
    )
    draw_math_readonly(
        preview.y.snapshot,
        y,
        fit_label_zoom(preview.y.snapshot, y, Y_LABEL_ZOOM),
        0,
        "Y axis label",
        _axis_document(editor, active, inactive, PlotAxis.Y).text(),
    )