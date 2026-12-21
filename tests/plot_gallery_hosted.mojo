"""Hosted plot gallery navigation, canvas-local input, and SVG export checks."""

from moxi import (
    CLICK_KIND,
    Event,
    PointerEvent,
    POINTER_MOVE_KIND,
    Rect,
    Scene,
    SoftwareSceneRenderer,
    test_check,
)
from std.collections import List
from moxi.host_file_export import (
    FILE_EXPORT_SAVED,
    acknowledge_hosted_file_export,
    hosted_file_export_status,
)
from moxi_demo.plot_catalog import (
    PLOT_GALLERY_CANVAS_ID,
    PLOT_GALLERY_NEXT_ID,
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


def main() raises:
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