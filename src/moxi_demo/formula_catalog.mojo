"""Formula editor lesson: shared axis demo math + live plot on portable hosts."""

from std.ffi import external_call

from moxi import ColumnView, Rect, Scene
from moxi.apple_bundle import ios_bundle_resource_path
from moxi.event import Event, NONE_KIND
from moxi.hosted_component import HostedMathSceneState
from moxi_math import open_math_font, math_font_is_open
from moxi_math.model import MathDocument
from moxi_math.input import poll_math_event
from moxi.event import MOD_COMMAND
from moxi_math.view import begin_math_scene, replay_hosted_math_canvas

from .plot_axis_lesson import (
    PLOT_AXIS_MATH_CANVAS,
    PLOT_AXIS_PLOT_CANVAS,
    PlotAxis,
    PlotAxisEditors,
    AxisPreview,
    build_plot_axis_column,
    paint_axis_labels,
    plot_axis_update,
    preview_plot,
    preview_scene,
)


def _math_font_path() raises -> String:
    for stem in ["STIXTwoMath-Regular.otf", "STIXTwoMath-Regular"]:
        var bundled = ios_bundle_resource_path(stem)
        if bundled != "":
            return bundled
    return "assets/math/STIXTwoMath-Regular.otf"


struct FormulaHostedDemo(HostedMathSceneState):
    var axes: PlotAxisEditors
    var preview: AxisPreview
    var plot_warm: Bool

    def __init__(out self) raises:
        self.axes = PlotAxisEditors()
        self.preview = AxisPreview()
        self.plot_warm = False

    def __init__(out self, *, copy: Self):
        self.axes = PlotAxisEditors(copy=copy.axes)
        self.preview = AxisPreview()
        self.plot_warm = copy.plot_warm

    def _document(self, axis: PlotAxis) -> MathDocument:
        return self.axes.document(axis)

    def _select_axis(mut self, axis: PlotAxis):
        self.axes.select_axis(axis)

    def _ensure_math_font(mut self) raises:
        if math_font_is_open():
            return
        open_math_font(_math_font_path())
        # Drop measurements taken while HarfBuzz/CoreText were unavailable.
        self.axes.editor.layout.cache.clear()

    def math_canvas_id(self) -> Int:
        return PLOT_AXIS_MATH_CANVAS

    def plot_canvas_id(self) -> Int:
        return PLOT_AXIS_PLOT_CANVAS

    def pump_math(mut self, view: ColumnView) -> Bool:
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
        self._ensure_math_font()
        var editor = self.axes.editor
        editor.prepare(view)
        external_call["moxi_math_keymap_begin", NoneType]()
        for key in String("acvx").codepoints():
            external_call["moxi_math_keymap_add", NoneType](
                Int32(ord(String(key))), Int32(MOD_COMMAND),
            )
        for binding in editor.keymap.bindings:
            external_call["moxi_math_keymap_add", NoneType](
                Int32(binding.key), Int32(binding.modifiers),
            )
        var snap = editor.layout.snapshot
        replay_hosted_math_canvas(
            snap, editor.state, editor.viewport, editor.zoom, editor.scroll_x,
        )
        external_call["moxi_host_math_flush", NoneType]()

    def present_plot_overlays(mut self, canvas: Rect) raises:
        self._ensure_math_font()
        self.preview.prepare(self.axes.editor, self.axes.active, self.axes.inactive)
        begin_math_scene(canvas)
        paint_axis_labels(self.preview, canvas, self.axes.editor, self.axes.active, self.axes.inactive)
        external_call["moxi_host_math_flush", NoneType]()

    def build(self, bounds: Rect) -> ColumnView:
        return build_plot_axis_column(self.axes, bounds)

    def update(mut self, event: Event, view: ColumnView) -> Bool:
        try:
            return plot_axis_update(self.axes, event, view)
        except e:
            _ = e
            return False

    def scene(mut self, bounds: Rect, canvas_id: Int) -> Scene:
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