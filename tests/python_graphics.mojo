"""Python values drive native scenes and retained Mojo plot interaction state."""
from std.python import Python
from moxi import App, Rect, Point, Event, test_check
from moxi.event import CLICK_KIND, POINTER_MOVE_KIND, POINTER_DOWN_KIND, POINTER_UP_KIND, DROP_KIND, SCROLL_KIND
from moxi.python_component import PythonComponent
from moxi.clipboard import MemoryClipboard
from moxi.view_node import ROOT_SCROLL_ID
from moxi_python.python_graphics import PythonGraphics
from moxi_python.python_window import dispatch_python_event


def main() raises:
    var module = Python.import_module("runpy").run_path("tests/python_graphics_fixture.py")
    var instance = module["GraphicsFixture"]()
    var app = App[PythonComponent](PythonComponent(instance), Rect(0, 0, 600, 500))
    var graphics = PythonGraphics()
    graphics.sync(app.component, app.view)
    test_check(len(graphics.nodes) == 2)
    var canvas_bounds = app.view.bounds_for(11)
    var drawing = graphics.scene_for(0)
    test_check(drawing.count() == 2)
    test_check(drawing.command(0).bounds.x == canvas_bounds.x + 4)
    test_check(drawing.command(1).text_style.size == 18)
    test_check(graphics.nodes[1].plot.data.row_count() == 3)
    test_check(graphics.nodes[1].plot.data.float_at("reading", 1) == 3)
    test_check(graphics.nodes[1].plot.data.string_at("group", 1) == "b")
    test_check(not graphics.nodes[1].plot.data.bool_at("enabled", 1))
    var point = graphics.nodes[1].plot.runtime.plot.screen_point(graphics.nodes[1].plot.runtime.plot.series[0].points[1])
    var event = Event()
    event.kind = POINTER_MOVE_KIND
    event.position = point
    test_check(graphics.dispatch(event, app.view))
    test_check(graphics.nodes[1].plot.runtime.hovered.row_key == 1)
    event.kind = CLICK_KIND
    test_check(graphics.dispatch(event, app.view))
    test_check(graphics.nodes[1].plot.selected_count() == 1)
    event.kind = SCROLL_KIND
    event.scroll_delta = Point(0, -8)
    test_check(graphics.dispatch(event, app.view))
    var domain = graphics.nodes[1].plot.runtime.plot.x_scale.data_min
    app.rebuild()
    graphics.sync(app.component, app.view)
    test_check(graphics.nodes[1].plot.selected_count() == 1)
    test_check(graphics.nodes[1].plot.runtime.plot.x_scale.data_min == domain)
    _ = app.resize(Rect(20, 30, 800, 500))
    graphics.sync(app.component, app.view)
    var moved = graphics.scene_for(0)
    test_check(moved.command(0).bounds.x == app.view.bounds_for(11).x + 4)
    instance.mutate_same_view()
    app.rebuild()
    graphics.sync(app.component, app.view)
    var changed = graphics.scene_for(0)
    test_check(changed.command(0).fill.green == 1)
    test_check(graphics.nodes[1].plot.data.float_at("reading", 0) == 8)
    var valid_signature = graphics.nodes[1].signature
    instance.invalidate_plot()
    app.rebuild()
    graphics.sync(app.component, app.view)
    test_check(graphics.nodes[1].error != "")
    test_check(graphics.nodes[1].signature == valid_signature)
    var diagnostic = graphics.scene_for(1)
    test_check(diagnostic.count() == 2)
    test_check(diagnostic.command(1).text == "Graphics error: Plot specification references unavailable or incompatible data fields")
    instance.recover_plot()
    app.rebuild()
    graphics.sync(app.component, app.view)
    test_check(not graphics.nodes[1].error)
    test_check(graphics.nodes[1].plot.data.float_at("reading", 0) == 9)
    event.kind = POINTER_DOWN_KIND
    event.position = Point(graphics.nodes[1].bounds.x + 100, graphics.nodes[1].bounds.y + 100)
    _ = graphics.dispatch(event, app.view)
    test_check(graphics.capture_id == 12)
    event.kind = DROP_KIND
    _ = graphics.dispatch(event, app.view)
    test_check(graphics.capture_id == -1)
    instance.remove_plot()
    app.rebuild()
    graphics.sync(app.component, app.view)
    test_check(len(graphics.nodes) == 1)
    test_check(graphics.focus_id == -1)
    var scroll_instance = module["ScrollableGraphicsFixture"]()
    var scroll_app = App[PythonComponent](PythonComponent(scroll_instance), Rect(0, 0, 600, 340))
    var scroll_graphics = PythonGraphics()
    var clipboard = MemoryClipboard()
    scroll_graphics.sync(scroll_app.component, scroll_app.view)
    test_check(scroll_app.view.scroll_max_offset(ROOT_SCROLL_ID) > 0)
    event.position = scroll_graphics.nodes[0].plot.runtime.plot.screen_point(scroll_graphics.nodes[0].plot.runtime.plot.series[0].points[1])
    event.kind = POINTER_DOWN_KIND
    _ = dispatch_python_event(scroll_app, scroll_graphics, event, clipboard)
    test_check(scroll_app.focus_id() == 12)
    event.kind = POINTER_UP_KIND
    test_check(dispatch_python_event(scroll_app, scroll_graphics, event, clipboard))
    test_check(scroll_graphics.nodes[0].plot.selected_count() == 1)
    test_check(scroll_graphics.capture_id == -1)
    event.kind = SCROLL_KIND
    event.scroll_delta = Point(0, 8)
    test_check(dispatch_python_event(scroll_app, scroll_graphics, event, clipboard))
    test_check(scroll_app.view.scroll_offset_for(ROOT_SCROLL_ID) == 0)
    event.position = Point(50, 290)
    test_check(dispatch_python_event(scroll_app, scroll_graphics, event, clipboard))
    test_check(scroll_app.view.scroll_offset_for(ROOT_SCROLL_ID) == 8)
    scroll_graphics.sync(scroll_app.component, scroll_app.view)
    var scrolled = scroll_graphics.scene_for(1)
    test_check(scrolled.command(0).bounds.y == scroll_app.view.bounds_for(11).y + 6)
    scroll_app.view.set_scroll_offset(ROOT_SCROLL_ID, 150)
    scroll_app.view.layout()
    scroll_graphics.sync(scroll_app.component, scroll_app.view)
    event.kind = POINTER_DOWN_KIND
    event.position = Point(50, scroll_app.view.bounds_for(12).y + 1)
    _ = scroll_graphics.dispatch(event, scroll_app.view)
    test_check(scroll_graphics.capture_id == -1)
    var snapshot_instance = module["SnapshotGraphicsFixture"]()
    var snapshot_app = App[PythonComponent](PythonComponent(snapshot_instance), Rect(0, 0, 600, 340))
    var snapshot_graphics = PythonGraphics()
    snapshot_graphics.sync(snapshot_app.component, snapshot_app.view)
    event.kind = CLICK_KIND
    event.position = snapshot_graphics.nodes[0].plot.runtime.plot.screen_point(snapshot_graphics.nodes[0].plot.runtime.plot.series[0].points[1])
    test_check(snapshot_graphics.dispatch(event, snapshot_app.view))
    snapshot_instance.poison_original_inputs()
    snapshot_app.rebuild()
    snapshot_graphics.sync(snapshot_app.component, snapshot_app.view)
    test_check(not snapshot_graphics.nodes[0].error)
    test_check(snapshot_graphics.nodes[0].plot.data.float_at("reading", 1) == 3)
    test_check(snapshot_graphics.nodes[0].plot.selected_count() == 1)
    print("Python graphics decoded drawing, typed data, native hover/select/zoom and retained rebuilds")
