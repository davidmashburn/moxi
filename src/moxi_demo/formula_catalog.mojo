"""Formula editor lesson: shared axis demo math + live plot on portable hosts."""

from moxi_math.host import default_math_font_path, publish_keymap, flush_math_scene

from moxi import ColumnView, Rect, Scene
from moxi.host_capabilities import HAS_MATH_TYPESETTING
from moxi.event import Event, NONE_KIND
from moxi.hosted_component import HostedMathSceneState
from moxi_math import open_math_font, math_font_is_open
from moxi_math.model import MathDocument
from moxi_math.input import poll_math_event
from moxi.event import TEXT_INPUT_KIND
from moxi.scene_text import SceneTextStyle
from moxi import Color
from moxi_math.model import parse_math, MathKind
from moxi_math.view import begin_math_scene, replay_hosted_math_canvas

from .plot_axis_lesson import (
    PLOT_AXIS_MATH_CANVAS,
    PLOT_AXIS_PLOT_CANVAS,
    PlotAxis, axis_label_viewport,
    PlotAxisEditors,
    AxisPreview,
    build_plot_axis_column,
    paint_axis_labels,
    plot_axis_update,
    preview_plot,
    preview_scene,
)


comptime X_SOURCE = 2107
comptime Y_SOURCE = 2108


struct _AxisSource(ImplicitlyCopyable):
    var raw: String
    var label: String
    var valid: Bool

    def __init__(out self, source: String):
        self.raw = source
        self.label = source
        self.valid = False
        comptime if not HAS_MATH_TYPESETTING:
            try:
                var doc = parse_math(source)
                if doc.nodes[doc.root].kind != MathKind.ERROR:
                    self.label = doc.text()
                    self.valid = True
            except:
                # Retain the draft, including input that exceeds parser limits.
                return


struct FormulaHostedDemo(HostedMathSceneState):
    var axes: PlotAxisEditors
    var preview: AxisPreview
    var plot_warm: Bool
    var x_source: _AxisSource
    var y_source: _AxisSource

    def __init__(out self) raises:
        self.axes = PlotAxisEditors()
        self.preview = AxisPreview()
        self.plot_warm = False
        self.x_source = _AxisSource(self.axes.document(PlotAxis.X).text())
        self.y_source = _AxisSource(self.axes.document(PlotAxis.Y).text())

    def __init__(out self, *, copy: Self):
        self.axes = PlotAxisEditors(copy=copy.axes)
        self.preview = AxisPreview()
        self.plot_warm = copy.plot_warm
        self.x_source = copy.x_source
        self.y_source = copy.y_source

    def _document(self, axis: PlotAxis) -> MathDocument:
        return self.axes.document(axis)

    def _select_axis(mut self, axis: PlotAxis):
        self.axes.select_axis(axis)

    def _ensure_math_font(mut self) raises:
        if math_font_is_open():
            return
        open_math_font(default_math_font_path())
        # Drop measurements taken while HarfBuzz/CoreText were unavailable.
        self.axes.editor.layout.cache.clear()

    def math_canvas_id(self) -> Int:
        return PLOT_AXIS_MATH_CANVAS

    def plot_canvas_id(self) -> Int:
        return PLOT_AXIS_PLOT_CANVAS

    def pump_math(mut self, view: ColumnView) -> Bool:
        comptime if not HAS_MATH_TYPESETTING:
            return False
        var changed = False
        self.axes.editor.viewport = view.bounds_for(PLOT_AXIS_MATH_CANVAS)
        var event = poll_math_event()
        while event.kind != NONE_KIND:
            try:
                if self.axes.editor.route(event):
                    changed = True
            except e:
                _ = e
            event = poll_math_event()
        return changed

    def present_math_canvas(mut self, view: ColumnView) raises:
        comptime if not HAS_MATH_TYPESETTING:
            return
        self._ensure_math_font()
        var editor = self.axes.editor
        editor.prepare(view)
        publish_keymap(editor)
        var snap = editor.layout.snapshot
        replay_hosted_math_canvas(
            snap, editor.state, editor.viewport, editor.zoom, editor.scroll_x,
        )
        flush_math_scene()

    def present_plot_overlays(mut self, canvas: Rect) raises:
        comptime if not HAS_MATH_TYPESETTING:
            return
        self._ensure_math_font()
        self.preview.prepare(self.axes.editor, self.axes.active, self.axes.inactive)
        begin_math_scene(canvas)
        paint_axis_labels(self.preview, canvas, self.axes.editor, self.axes.active, self.axes.inactive)
        flush_math_scene()

    def build(self, bounds: Rect) -> ColumnView:
        comptime if not HAS_MATH_TYPESETTING:
            var column = ColumnView(bounds, 18, 8)
            column.add_label(1, "Plot axis labels · source editor", 32)
            column.add_label(2, "X axis" if self.x_source.valid else "Check X axis notation", 22)
            column.add_text_input(X_SOURCE, self.x_source.raw, 44)
            column.set_accessibility_label(X_SOURCE, "X axis notation")
            column.add_label(3, "Y axis" if self.y_source.valid else "Check Y axis notation", 22)
            column.add_text_input(Y_SOURCE, self.y_source.raw, 44)
            column.set_accessibility_label(Y_SOURCE, "Y axis notation")
            column.add_canvas(PLOT_AXIS_PLOT_CANVAS, "", max(Float32(200), bounds.height - 260))
            column.layout()
            return column^
        return build_plot_axis_column(self.axes, bounds)

    def update(mut self, event: Event, view: ColumnView) -> Bool:
        comptime if not HAS_MATH_TYPESETTING:
            if event.kind != TEXT_INPUT_KIND:
                return False
            if event.target == X_SOURCE:
                self.x_source = _AxisSource(event.text)
                return True
            if event.target == Y_SOURCE:
                self.y_source = _AxisSource(event.text)
                return True
            return False
        try:
            return plot_axis_update(self.axes, event, view)
        except e:
            _ = e
            return False

    def scene(mut self, bounds: Rect, canvas_id: Int) -> Scene:
        comptime if not HAS_MATH_TYPESETTING:
            var chart = preview_plot(bounds, self.preview)
            var result = preview_scene(bounds, chart)
            for axis in [PlotAxis.X, PlotAxis.Y]:
                var source = self.x_source if axis == PlotAxis.X else self.y_source
                var ink = Color(0.12, 0.22, 0.23, 1)
                if not source.valid:
                    ink = Color(0.8, 0.1, 0.1, 1)
                var area = axis_label_viewport(bounds, chart, axis)
                result.append_text_styled(X_SOURCE if axis == PlotAxis.X else Y_SOURCE,
                                          source.label, area, ink, SceneTextStyle())
            return result^
        if canvas_id != PLOT_AXIS_PLOT_CANVAS:
            return Scene()
        try:
            self._ensure_math_font()
            if not self.plot_warm:
                self.preview.prepare(self.axes.editor, self.axes.active, self.axes.inactive)
                self.plot_warm = True
            var plot = preview_plot(bounds, self.preview)
            return preview_scene(bounds, plot)
        except e:
            _ = e
            return Scene()