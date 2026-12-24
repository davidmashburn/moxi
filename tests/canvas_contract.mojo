"""Behavioral replay of the public canvas through actual ordinary components."""
from std.collections import List
from moxi import App, Component, Rect, Point, Event, test_check
from moxi.event import *
from moxi_canvas import *
from moxi_canvas.native import canvas_accessibility
from moxi_canvas.surface import ID_STRIDE
from canvas_demo.nodes import RichNode
from canvas_demo.fixtures import rich_probe, freeform_graph


def check(value: Bool, name: String) raises:
    if not value:
        raise Error(name)


def pointer(kind: Int, x: Float32, y: Float32, id: Int = 0) -> Event:
    var event = Event()
    event.kind = kind
    event.position = Point(x, y)
    event.pointer_id = id
    return event


def check_accessibility_clips[Child: Component & Deinitable](app: App[CanvasView[Child]]) raises:
    # Deliberately retain the old scan as an independent reference for indexed
    # publication, including missing parents and bounded cycle handling.
    var expected = app.accessibility()
    var actual = canvas_accessibility(app)
    check(actual.count() == expected.count(), "AX count preserved")
    for i in range(expected.count()):
        var bounds = expected.nodes[i].bounds.intersection(app.root_bounds)
        var parent = expected.nodes[i].parent_id
        var remaining = len(app.view.children)
        while parent >= 0 and remaining > 0:
            remaining -= 1
            var found = False
            for node in app.view.children:
                if node.id == parent:
                    if node.clip_children:
                        bounds = bounds.intersection(node.bounds)
                    parent = node.parent_id
                    found = True
                    break
            if not found:
                break
        var node = actual.nodes[i]
        var original = expected.nodes[i]
        check(node.bounds.x == bounds.x and node.bounds.y == bounds.y and node.bounds.width == bounds.width and node.bounds.height == bounds.height, "AX ancestor intersection equals reference")
        check(node.id == original.id and node.parent_id == original.parent_id and node.role == original.role and node.label == original.label and node.value == original.value and node.hint == original.hint, "AX identity and text preserved")
        check(node.enabled == original.enabled and node.focused == original.focused and node.selected == original.selected and node.checked == original.checked and node.expanded == original.expanded and node.actions == original.actions, "AX state and actions preserved")
        check(node.has_value_range == original.has_value_range and node.value_min == original.value_min and node.value_max == original.value_max and node.value_now == original.value_now, "AX range preserved")


def key(code: Int, modifiers: Int = 0) -> Event:
    var event = Event()
    event.kind = KEY_DOWN_KIND
    event.key = code
    event.modifiers = modifiers
    return event


def check_mount_ownership() raises:
    var doc = CanvasDocument()
    doc.add(CanvasObject(31, Rect(0, 0, 240, 320), "Hidden", hidden=True))
    doc.add(CanvasObject(17, Rect(10, 10, 240, 320), "A"))
    doc.add(CanvasObject(42, Rect(270, 10, 240, 320), "Group", -1, ObjectKind.GROUP))
    doc.add(CanvasObject(8, Rect(530, 10, 240, 320), "B"))
    var canvas = CanvasView[RichNode](doc)
    canvas.mount(31, RichNode("Hidden"))
    canvas.mount(8, RichNode("Second"))
    canvas.mount(17, RichNode("First"))
    var app = App(canvas, Rect(0, 0, 1060, 780))
    var first = canvas.control_id(17, 1)
    var second = canvas.control_id(8, 1)
    var labels = List[String]()
    for node in app.view.children:
        if node.id == first or node.id == second:
            labels.append(node.text)
    check(len(labels) == 2 and labels[0] == "First" and labels[1] == "Second", "mount labels follow document owners")
    check(app.view.bounds_for(canvas.control_id(31, 1)).width == 0, "hidden child stays unpublished")
    check(app.view.bounds_for(canvas.control_id(42, ID_STRIDE - 1)).width > 0, "unmounted group keeps its panel")
    check(app.view.bounds_for(canvas.control_id(42, 1)).width == 0, "unmounted group has no child")
    var other_builds = app.component.mounts[1].builds
    var button = app.view.bounds_for(canvas.control_id(17, 2))
    for kind in List[Int]([POINTER_DOWN_KIND, POINTER_UP_KIND]):
        _ = dispatch_canvas(app, pointer(kind, button.x + 10, button.y + 10))
    check(app.component.mounts[2].child.clicks == 1 and app.component.mounts[1].child.clicks == 0, "only the displayed owner handles the button")
    check(app.component.mounts[1].builds == other_builds, "sibling layout retained")
    _ = invoke_canvas(app, CanvasCommand.LEAVE_CONTROLS)
    app.component.state.select(17)
    check(invoke_canvas(app, CanvasCommand.DELETE), "delete reordered child")
    check(app.view.bounds_for(first).width == 0 and app.view.bounds_for(second).width > 0, "deleted mount stays unpublished")
    check(invoke_canvas(app, CanvasCommand.UNDO), "restore reordered child")
    check(app.component.mounts[2].child.clicks == 1 and app.view.bounds_for(first).width > 0, "undo preserves owner state")
    app.component.state.select(17)
    _ = invoke_canvas(app, CanvasCommand.ENTER_CONTROLS)
    var field = app.view.bounds_for(first)
    check(app.runtime.focus_id() == first and app.runtime.hit_test(Point(field.x + 10, field.y + 10)) == first, "restored editor owns focus and hit")
    _ = invoke_canvas(app, CanvasCommand.LEAVE_CONTROLS)
    check(invoke_canvas(app, CanvasCommand.REDO) and app.view.bounds_for(first).width == 0, "redo hides retained child")


def check_canvas_wheel() raises:
    var app = App(rich_probe(), Rect(0, 0, 1060, 780))
    var clip = app.component.interaction_clip()
    var at = Point(clip.x + clip.width / 2, clip.y + clip.height / 2)
    var camera = app.component.state.camera
    var builds = app.execution_work_counters().parent_builds
    check(dispatch_canvas(app, Event(ScrollEvent(at, Point(8, 0)))), "wheel pans")
    var panned = app.component.state.camera
    check(abs((camera.x - panned.x) * camera.zoom - 8) < 0.001, "one 8 px pan")
    check(app.execution_work_counters().parent_builds == builds + 1, "one pan publication")

    var zoom = Event(ScrollEvent(at, Point(0, 10)))
    zoom.modifiers = MOD_COMMAND
    check(dispatch_canvas(app, zoom), "Command-wheel zooms")
    var zoomed = app.component.state.camera
    check(abs(zoomed.zoom / panned.zoom - 1.1) < 0.000001, "one zoom step")
    check(app.execution_work_counters().parent_builds == builds + 2, "one zoom publication")
    var anchor = WindowPoint(at.x, at.y)
    var old = panned.unproject(anchor)
    var new = zoomed.unproject(anchor)
    check(abs(old.x - new.x) < 0.001 and abs(old.y - new.y) < 0.001, "wheel zoom anchor")
    check(app.component.state.history.cursor == 0, "camera gestures leave document history alone")

    var margin = Event(ScrollEvent(Point(5, 5), Point(0, -12)))
    check(dispatch_canvas(app, margin), "wheel outside the clip scrolls the canvas margin")
    check(app.component.parent_scroll == 12, "margin scrolls once")


def main() raises:
    check_canvas_wheel()
    check_mount_ownership()
    var camera = Camera(Rect(17, 83, 900, 600))
    camera.x = 999500
    camera.y = -999500
    var point = WorldPoint(999523.25, -999480.5)
    for zoom in List[Float64]([0.1, 0.75, 1.0, 4.0]):
        camera.zoom = zoom
        var roundtrip = camera.unproject(camera.project(point))
        check(abs(roundtrip.x - point.x) < 0.001 and abs(roundtrip.y - point.y) < 0.001, "coordinate inverse")
    var anchor = Point(400, 300)
    var old = camera.unproject(WindowPoint(anchor.x, anchor.y))
    camera.zoom_at(1.5, anchor)
    var after = camera.unproject(WindowPoint(anchor.x, anchor.y))
    check(abs(old.x - after.x) < 0.001, "zoom anchor")
    var app = App(rich_probe(), Rect(0, 0, 1060, 780))
    check_accessibility_clips(app)
    var first = app.component.document.world_bounds(1)
    var input_bounds = app.view.bounds_for(11001)
    _ = dispatch_canvas(app, pointer(POINTER_DOWN_KIND, input_bounds.x + 20, input_bounds.y + 10))
    _ = dispatch_canvas(app, pointer(POINTER_UP_KIND, input_bounds.x + 20, input_bounds.y + 10))
    check(app.component.state.session == SessionKind.IDLE and app.runtime.focus_id() == 11001, "text owns pointer/focus")
    var input = Event()
    input.kind = TEXT_INPUT_KIND
    input.text = "!"
    _ = dispatch_canvas(app, input)
    check("!" in app.component.mounts[0].child.input.text, "text routed to ordinary child")
    check_accessibility_clips(app)
    _ = dispatch_canvas(app, key(KEY_A, MOD_COMMAND))
    _ = dispatch_canvas(app, key(KEY_C, MOD_COMMAND))
    check(app.clipboard_text() == app.component.mounts[0].child.input.text, "ordinary clipboard selection")
    var comp = Event()
    comp.kind = COMPOSITION_UPDATE_KIND
    comp.text = "仮"
    comp.selection_start = 0
    comp.selection_end = 1
    _ = dispatch_canvas(app, comp)
    check(app.component.mounts[0].child.input.has_composition(), "synthetic composition retained")
    _ = dispatch_canvas(app, key(KEY_ESCAPE))
    check(not app.component.mounts[0].child.input.has_composition() and app.component.editor == 1, "escape ends inner composition")
    _ = dispatch_canvas(app, key(KEY_ESCAPE))
    var content_port = app.component.document.anchor(11)
    var button = app.view.bounds_for(11002)
    _ = dispatch_canvas(app, pointer(POINTER_DOWN_KIND, button.x + 15, button.y + 10))
    _ = dispatch_canvas(app, pointer(POINTER_UP_KIND, button.x + 15, button.y + 10))
    check(app.component.mounts[0].child.clicks == 1, "button activation exactly once")
    check(app.component.document.anchor(11).y > content_port.y, "content growth atomically publishes port geometry")
    check(app.component.state.session == SessionKind.IDLE and app.component.control_pointer < 0, "button release clears capture")
    var slider = app.view.bounds_for(11003)
    _ = dispatch_canvas(app, pointer(POINTER_DOWN_KIND, slider.x + 10, slider.y + 10))
    _ = dispatch_canvas(app, pointer(POINTER_MOVE_KIND, slider.x + slider.width - 2, slider.y + 10))
    _ = dispatch_canvas(app, pointer(POINTER_UP_KIND, slider.x + slider.width - 2, slider.y + 10))
    check(app.component.mounts[0].child.slider.value > 90, "slider owns drag")
    check(app.component.document.world_bounds(1).x == first.x, "controls never move document")
    _ = invoke_canvas(app, CanvasCommand.LEAVE_CONTROLS)
    var cursor = app.component.state.history.cursor
    _ = dispatch_canvas(app, pointer(POINTER_DOWN_KIND, 80, 145))
    _ = dispatch_canvas(app, pointer(POINTER_MOVE_KIND, 82, 146))
    check(not app.component.state.active, "screen threshold")
    _ = dispatch_canvas(app, pointer(POINTER_MOVE_KIND, 140, 175))
    check(app.component.state.preview(app.component.document).world_bounds(1).x == first.x + 60, "move preview")
    var scroll = Event()
    scroll.kind = SCROLL_KIND
    scroll.position = Point(200, 200)
    scroll.scroll_delta = Point(0, 10)
    scroll.modifiers = MOD_COMMAND
    var zoom = app.component.state.camera.zoom
    _ = dispatch_canvas(app, scroll)
    check(app.component.state.camera.zoom == zoom, "zoom frozen during drag")
    _ = dispatch_canvas(app, key(KEY_ESCAPE))
    check(app.component.document.world_bounds(1).x == first.x and app.component.state.history.cursor == cursor, "cancel restores without history")
    _ = dispatch_canvas(app, pointer(POINTER_DOWN_KIND, 80, 145))
    _ = dispatch_canvas(app, pointer(POINTER_MOVE_KIND, 140, 175))
    _ = dispatch_canvas(app, pointer(POINTER_UP_KIND, 140, 175))
    check(app.component.document.world_bounds(1).x == first.x + 60 and app.component.state.history.cursor == cursor + 1, "raw release commits one undo")
    _ = invoke_canvas(app, CanvasCommand.UNDO)
    check(app.component.document.world_bounds(1).x == first.x, "move undo")
    _ = invoke_canvas(app, CanvasCommand.MOVE)
    for i in range(10):
        _ = dispatch_canvas(app, key(KEY_RIGHT))
    _ = dispatch_canvas(app, key(KEY_ENTER))
    check(app.component.document.world_bounds(1).x == first.x + 10 and app.component.state.history.cursor == cursor + 1, "repeat coalesced keyboard move")
    var old_port = app.component.document.anchor(11)
    _ = invoke_canvas(app, CanvasCommand.RESIZE)
    _ = dispatch_canvas(app, key(KEY_RIGHT, MOD_SHIFT))
    _ = dispatch_canvas(app, key(KEY_ENTER))
    check(app.component.document.anchor(11).x == old_port.x + 10, "resize publishes port")
    var before_builds = app.component.mounts[0].builds
    var other_builds = app.component.mounts[1].builds
    for i in range(10):
        _ = invoke_canvas(app, CanvasCommand.ZOOM_OUT)
    check(app.component.mounts[0].builds == before_builds and app.component.mounts[1].builds == other_builds, "camera does no component measurement")
    check(app.execution_work_counters().root_fallbacks == 0, "no root fallback")
    var ax = canvas_accessibility(app)
    for node in ax.nodes:
        if node.id == 11001:
            check(node.bounds.width <= app.view.bounds_for(11001).width, "semantics clip agrees")
    check_accessibility_clips(app)
    # Repeated calls must use this publication's current clips and ancestry.
    # Change only the view inputs to the clip projection, then rebuild them.
    for i in range(len(app.view.children)):
        if app.view.children[i].id == app.component.control_id(1, 999):
            app.view.children[i].clip_children = True
            app.view.children[i].bounds = Rect(22, 104, 7, 9)
        elif app.view.children[i].id == app.component.control_id(2, 999):
            app.view.children[i].parent_id = app.component.control_id(1, 999)
    check_accessibility_clips(app)
    for i in range(len(app.view.children)):
        if app.view.children[i].id == app.component.control_id(1, 999):
            app.view.children[i].parent_id = app.component.control_id(2, 999)
    check_accessibility_clips(app)  # A malformed ancestry cycle remains bounded.
    for i in range(len(app.view.children)):
        if app.view.children[i].id == app.component.control_id(1, 999):
            app.view.children[i].parent_id = 999999
    check_accessibility_clips(app)  # Missing ancestors retain the prior behavior.
    app.rebuild_localized()
    check_accessibility_clips(app)
    app.component.state.select(1)
    _ = invoke_canvas(app, CanvasCommand.MOVE)
    app.component.document.revision += 1
    _ = dispatch_canvas(app, key(KEY_RIGHT))
    _ = dispatch_canvas(app, key(KEY_ENTER))
    check(app.component.state.session == SessionKind.IDLE, "stale preview rejected")
    print("rich canvas contract PASS")
