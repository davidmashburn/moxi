"""Hosted plot gallery navigation, canvas-local input, and SVG export checks."""

from moxi import (
    App,
    KeyEvent,
    KEY_RIGHT,
    KEY_UP,
    KEY_DOWN,
    CLICK_KIND,
    Event,
    ClickEvent,
    Point,
    PointerEvent,
    POINTER_MOVE_KIND,
    Rect,
    Scene,
    SoftwareSceneRenderer,
    test_check,
)
from std.collections import List
from moxi import app_host
from moxi.hosted_component import HostedPointerCapture, dispatch_component_pointer
from moxi.host_file_export import (
    FILE_EXPORT_SAVED,
    acknowledge_hosted_file_export,
    hosted_file_export_status,
)
from moxi_demo.plot_catalog import (
    PLOT_GALLERY_CANVAS_ID,
    PLOT_GALLERY_NEXT_ID,
    PLOT_GALLERY_PREV_ID,
    PLOT_GALLERY_REFRESH_ID,
    PlotGalleryDemo,
    PlotSvgDemo,
)
from moxi_demo.plot_scene_lesson import PLOT_SVG_EXPORT_ID
from moxi_demo.plot_gallery_lesson import PlotGalleryPanel


def _tick_label_boxes_overlap(labels: List[Rect]) -> Bool:
    for left in range(len(labels) - 1):
        var a = labels[left]
        var b = labels[left + 1]
        if (
            a.x < b.x + b.width
            and b.x < a.x + a.width
            and a.y < b.y + b.height
            and b.y < a.y + a.height
        ):
            return True
    return False


def _collect_x_tick_bounds(scene: Scene) raises -> List[Rect]:
    var boxes = List[Rect]()
    for index in range(scene.count()):
        var command = scene.command(index)
        if 700 <= command.id <= 709 and command.text:
            boxes.append(command.bounds)
    for left in range(len(boxes)):
        for right in range(left + 1, len(boxes)):
            if boxes[right].x < boxes[left].x:
                var swap = boxes[left]
                boxes[left] = boxes[right]
                boxes[right] = swap
    return boxes^


def plot_scene_checksum(mut demo: PlotGalleryDemo, bounds: Rect) raises -> Int:
    var view = demo.build(bounds)
    var canvas = view.bounds_for(PLOT_GALLERY_CANVAS_ID)
    var scene = demo.scene(canvas, PLOT_GALLERY_CANVAS_ID)
    var renderer = SoftwareSceneRenderer(Int(canvas.width), Int(canvas.height))
    renderer.render_scene(scene)
    return renderer.checksum()


def test_hosted_selection() raises:
    # Nonzero content origin catches accidental viewport-coordinate dispatch.
    var bounds = Rect(13.0, 21.0, 402.0, 812.0)
    var demo = PlotGalleryDemo()
    var view = demo.build(bounds)
    var canvas = view.bounds_for(PLOT_GALLERY_CANVAS_ID)
    _ = demo.scene(canvas, PLOT_GALLERY_CANVAS_ID)
    var next = Event()
    next.kind = CLICK_KIND
    next.target = PLOT_GALLERY_NEXT_ID
    var prev = Event()
    prev.kind = CLICK_KIND
    prev.target = PLOT_GALLERY_PREV_ID
    test_check(demo.telemetry.selected_count() == 0)
    var domain_before = demo.telemetry.runtime.plot.x_scale.data_max
    test_check(demo.update(next, view))
    _ = demo.scene(canvas, PLOT_GALLERY_CANVAS_ID)
    test_check(demo.linked.selected_count() == 0)
    test_check(demo.telemetry.selected_count() == 0)
    test_check(demo.telemetry.runtime.plot.x_scale.data_max == domain_before)
    test_check(demo.update(prev, view))
    _ = demo.scene(canvas, PLOT_GALLERY_CANVAS_ID)
    var local = demo.telemetry.runtime.plot.screen_point(
        demo.telemetry.runtime.plot.series[0].points[0]
    )
    var hit = demo.telemetry.runtime.hit_test(local)
    test_check(hit.found())
    var click = Event(ClickEvent(Point(canvas.x + local.x, canvas.y + local.y)))
    click.target = PLOT_GALLERY_CANVAS_ID
    test_check(demo.update(click, view))
    test_check(demo.telemetry.selected_count() == 1)
    test_check(demo.telemetry.runtime.selection().contains(hit.row_key))
    test_check(demo.update(next, view))
    _ = demo.scene(canvas, PLOT_GALLERY_CANVAS_ID)
    test_check(demo.linked.selected_count() == 1)
    test_check(demo.linked.runtime.selection().contains(hit.row_key))
    test_check(demo.telemetry.selected_count() == 1)
    test_check(demo.update(prev, view))
    _ = demo.scene(canvas, PLOT_GALLERY_CANVAS_ID)
    test_check(demo.telemetry.selected_count() == 1)
    var other_local = demo.telemetry.runtime.plot.screen_point(
        demo.telemetry.runtime.plot.series[0].points[5]
    )
    var other_hit = demo.telemetry.runtime.hit_test(other_local)
    test_check(other_hit.found() and other_hit.row_key != hit.row_key)
    var other_click = Event(ClickEvent(Point(
        canvas.x + other_local.x, canvas.y + other_local.y
    )))
    # Untargeted content events use the same localization after hit routing.
    test_check(demo.update(other_click, view))
    test_check(demo.telemetry.selected_count() == 1)
    test_check(demo.update(next, view))
    _ = demo.scene(canvas, PLOT_GALLERY_CANVAS_ID)
    test_check(demo.linked.selected_count() == 1)
    test_check(demo.linked.runtime.selection().contains(other_hit.row_key))
    test_check(not demo.linked.runtime.selection().contains(hit.row_key))


def test_hosted_pointer_selection() raises:
    var bounds = Rect(13.0, 21.0, 402.0, 812.0)
    var demo = PlotGalleryDemo()
    var view = demo.build(bounds)
    var canvas = view.bounds_for(PLOT_GALLERY_CANVAS_ID)
    _ = demo.scene(canvas, PLOT_GALLERY_CANVAS_ID)
    var local = demo.telemetry.runtime.plot.screen_point(
        demo.telemetry.runtime.plot.series[0].points[0]
    )
    var point = Point(canvas.x + local.x, canvas.y + local.y)
    var hit = demo.telemetry.runtime.hit_test(local)
    test_check(hit.found())
    var capture = HostedPointerCapture()
    _ = dispatch_component_pointer(
        demo, bounds, app_host.TOUCH_BEGIN, 7, point.x, point.y, capture,
    )
    test_check(demo.telemetry.selected_count() == 0)
    _ = dispatch_component_pointer(
        demo, bounds, app_host.TOUCH_END, 7, point.x, point.y, capture,
    )
    if demo.telemetry.selected_count() != 1:
        raise Error("hosted gallery pointer release did not select one row")
    test_check(demo.telemetry.runtime.selection().contains(hit.row_key))
    test_check(not demo.telemetry.runtime.dragging)

    var next = view.bounds_for(PLOT_GALLERY_NEXT_ID)
    _ = dispatch_component_pointer(
        demo, bounds, app_host.TOUCH_BEGIN, 8, next.x + 2, next.y + 2, capture,
    )
    _ = dispatch_component_pointer(
        demo, bounds, app_host.TOUCH_END, 8, next.x + 2, next.y + 2, capture,
    )
    test_check(demo.panel == PlotGalleryPanel.LINKED)
    _ = demo.scene(canvas, PLOT_GALLERY_CANVAS_ID)
    test_check(demo.linked.selected_count() == 1)
    test_check(demo.linked.runtime.selection().contains(hit.row_key))

    var drag = PlotGalleryDemo()
    _ = drag.scene(canvas, PLOT_GALLERY_CANVAS_ID)
    var domain_before = drag.telemetry.runtime.plot.x_scale.data_min
    _ = dispatch_component_pointer(
        drag, bounds, app_host.TOUCH_BEGIN, 9, point.x, point.y, capture,
    )
    _ = dispatch_component_pointer(
        drag, bounds, app_host.TOUCH_UPDATE, 9, point.x + 30, point.y, capture,
    )
    # Returning to the press point must not turn a completed drag into a tap.
    _ = dispatch_component_pointer(
        drag, bounds, app_host.TOUCH_END, 9, point.x, point.y, capture,
    )
    test_check(drag.telemetry.selected_count() == 0)
    test_check(not drag.telemetry.runtime.dragging)
    test_check(drag.telemetry.runtime.plot.x_scale.data_min != domain_before)
    _ = dispatch_component_pointer(
        drag, bounds, app_host.TOUCH_END, 9, point.x, point.y, capture,
    )
    test_check(drag.telemetry.selected_count() == 0)


def test_canvas_arrows() raises:
    var app = App[PlotGalleryDemo](PlotGalleryDemo(), Rect(0, 0, 600, 800))
    var canvas = app.view.bounds_for(PLOT_GALLERY_CANVAS_ID)
    _ = app.component.scene(canvas, PLOT_GALLERY_CANVAS_ID)
    _ = app.runtime.set_focus(PLOT_GALLERY_CANVAS_ID)
    test_check(app.dispatch(Event(KeyEvent(KEY_RIGHT, 0))))
    test_check(app.component.telemetry.runtime.hovered.found())
    var first_series = app.component.telemetry.runtime.hovered.series_id
    test_check(app.dispatch(Event(KeyEvent(KEY_DOWN, 0))))
    test_check(app.component.telemetry.runtime.hovered.series_id != first_series)
    test_check(app.dispatch(Event(KeyEvent(KEY_UP, 0))))
    test_check(app.focus_id() == PLOT_GALLERY_CANVAS_ID)
    test_check(app.component.telemetry.runtime.hovered.series_id == first_series)
    # Another Up cannot select an earlier series. The plot still owns it.
    _ = app.dispatch(Event(KeyEvent(KEY_UP, 0)))
    test_check(app.focus_id() == PLOT_GALLERY_CANVAS_ID)
    app.component.panel = PlotGalleryPanel.HISTOGRAM
    app.rebuild()
    test_check(app.focus_id() == PLOT_GALLERY_CANVAS_ID)
    test_check(app.dispatch(Event(KeyEvent(KEY_UP, 0))))
    test_check(app.focus_id() != PLOT_GALLERY_CANVAS_ID)


def main() raises:
    test_canvas_arrows()
    test_hosted_selection()
    test_hosted_pointer_selection()
    var bounds = Rect(0.0, 0.0, 390.0, 720.0)
    var demo = PlotGalleryDemo()
    var telemetry_checksum = plot_scene_checksum(demo, bounds)
    test_check(demo.panel == PlotGalleryPanel.TELEMETRY)
    test_check(telemetry_checksum != 0)

    var view = demo.build(bounds)
    var canvas = view.bounds_for(PLOT_GALLERY_CANVAS_ID)
    var refresh_bounds = view.bounds_for(PLOT_GALLERY_REFRESH_ID)
    test_check(canvas.y >= refresh_bounds.y + refresh_bounds.height)
    test_check(canvas.y + canvas.height <= bounds.y + bounds.height + 1.0)
    demo.telemetry.set_bounds(canvas)
    test_check(demo.telemetry.runtime.plot.plot_area.x >= 40.0)
    var scene = demo.scene(canvas, PLOT_GALLERY_CANVAS_ID)
    for index in range(scene.count()):
        var command = scene.command(index)
        if command.text.startswith("."):
            if 930512 <= command.id < 930768 or 720 <= command.id <= 725:
                raise Error("y tick label clipped: ", command.text)
    var phone_bounds = Rect(0.0, 0.0, 402.0, 874.0)
    var phone_view = demo.build(phone_bounds)
    var phone_canvas = phone_view.bounds_for(PLOT_GALLERY_CANVAS_ID)
    demo.telemetry.set_bounds(phone_canvas)
    var phone_scene = demo.telemetry.build_scene()
    var x_ticks = _collect_x_tick_bounds(phone_scene)
    test_check(len(x_ticks) >= 2)
    test_check(not _tick_label_boxes_overlap(x_ticks))
    var point = demo.telemetry.runtime.plot.screen_point(
        demo.telemetry.runtime.plot.series[0].points[0]
    )
    test_check(demo.telemetry.dispatch(Event(PointerEvent(POINTER_MOVE_KIND, point))))

    var next = Event()
    next.kind = CLICK_KIND
    next.target = PLOT_GALLERY_NEXT_ID
    test_check(demo.update(next, view))
    test_check(demo.panel == PlotGalleryPanel.LINKED)
    test_check(demo.scene(canvas, PLOT_GALLERY_CANVAS_ID).count() > 0)

    test_check(demo.update(next, view))
    test_check(demo.panel == PlotGalleryPanel.HISTOGRAM)
    var hist_checksum = plot_scene_checksum(demo, bounds)
    test_check(hist_checksum != telemetry_checksum)

    var refresh = Event()
    refresh.kind = CLICK_KIND
    refresh.target = PLOT_GALLERY_REFRESH_ID
    var version_before = demo.data.version
    test_check(demo.update(refresh, view))
    test_check(demo.data.version > version_before)

    var svg = PlotSvgDemo()
    svg._ensure_metrics(canvas)
    test_check(svg.metrics.markup_bytes > 500)
    test_check(svg.metrics.starts_with_svg)
    var export_view = svg.build(bounds)
    var export_event = Event()
    export_event.kind = CLICK_KIND
    export_event.target = PLOT_SVG_EXPORT_ID
    test_check(svg.update(export_event, export_view))
    test_check(svg.export_markup.startswith("<svg"))
    test_check(hosted_file_export_status() == FILE_EXPORT_SAVED)
    acknowledge_hosted_file_export()

    print("PASS plot gallery hosted lesson")
