"""Hosted plot SVG click-to-file export boundary with a test sink."""

from std.collections import List
from std.ffi import external_call

from moxi import ACTION_PRESS, SemanticActionEvent, CLICK_KIND, Event, Rect, SvgSceneRenderer, test_check
from moxi.host_file_export import (
    FILE_EXPORT_CANCELLED,
    FILE_EXPORT_IDLE,
    FILE_EXPORT_SAVED,
    acknowledge_hosted_file_export,
    hosted_file_export_status,
    offer_hosted_file_export,
)
from moxi_demo.plot_catalog import PlotSvgDemo, PLOT_SVG_CANVAS_ID
from moxi_demo.plot_scene_lesson import PLOT_SVG_EXPORT_ID, plot_svg_scene_for_bounds


def _test_last_export() raises -> String:
    var buffer = List[UInt8]()
    buffer.resize(65536, fill=0)
    var length = external_call["moxi_host_test_last_file_export", Int32](
        buffer.unsafe_ptr(), Int32(len(buffer))
    )
    test_check(length > 500)
    buffer.resize(Int(length), fill=0)
    return String(from_utf8=buffer)


def _test_cancel_next_export():
    external_call["moxi_host_test_cancel_next_file_export", NoneType]()


def main() raises:
    var bounds = Rect(0.0, 0.0, 390.0, 720.0)
    var demo = PlotSvgDemo()
    var view = demo.build(bounds)
    var button = view.bounds_for(PLOT_SVG_EXPORT_ID)
    test_check(button.height > 0 and button.y + button.height <= bounds.height)
    var canvas = view.bounds_for(PLOT_SVG_CANVAS_ID)
    test_check(canvas.y + canvas.height <= button.y)
    var expected_renderer = SvgSceneRenderer(
        Int(canvas.width), Int(canvas.height)
    )
    expected_renderer.render_scene(plot_svg_scene_for_bounds(canvas))
    var expected_markup = expected_renderer.markup()

    var export_event = Event()
    export_event.kind = CLICK_KIND
    export_event.target = PLOT_SVG_EXPORT_ID
    test_check(demo.update(export_event, view))
    test_check(not demo.metrics_ready)
    test_check(demo.export_markup == expected_markup)
    test_check(hosted_file_export_status() == FILE_EXPORT_SAVED)
    var captured = _test_last_export()
    test_check(captured == demo.export_markup)
    test_check(captured.startswith("<svg"))
    acknowledge_hosted_file_export()
    test_check(hosted_file_export_status() == FILE_EXPORT_IDLE)

    _test_cancel_next_export()
    test_check(demo.update(export_event, view))
    test_check(hosted_file_export_status() == FILE_EXPORT_CANCELLED)
    _ = demo.hosted_label_text(20, "")
    test_check(hosted_file_export_status() == FILE_EXPORT_IDLE)

    var resized = demo.build(Rect(0, 0, 640, 480))
    var press = Event(SemanticActionEvent(PLOT_SVG_EXPORT_ID, ACTION_PRESS))
    test_check(demo.update(press, resized))
    test_check(demo.export_markup != expected_markup)
    test_check(_test_last_export() == demo.export_markup)
    test_check(hosted_file_export_status() == FILE_EXPORT_SAVED)
    test_check(not offer_hosted_file_export("x.svg", "image/svg+xml", expected_markup))
    acknowledge_hosted_file_export()

    print("PASS plot svg hosted file export")