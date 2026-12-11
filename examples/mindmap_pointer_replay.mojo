"""Replay mouse gestures on the 19 Days document through AppKit's event queue."""
from std.ffi import external_call
from moxi import Point
from moxi.event import *
from moxi.native_instance import MacOSWindowInstance
from moxi.macos import MacOSRenderer, MacOSCanvasSceneRenderer
from moxi_mindmap.native import render_mindmap
from moxi_mindmap.application import MindMapApp, MapMode
from moxi_mindmap.commands import MapCommand
from moxi_mindmap.model import Side
from moxi_mindmap.codec import encode

@fieldwise_init
struct MousePhase(ImplicitlyCopyable):
    var value: Int
    comptime DOWN = Self(0)
    comptime DRAG = Self(1)
    comptime UP = Self(2)


def mouse(mut map: MindMapApp, mut window: MacOSWindowInstance, phase: MousePhase, point: Point, count: Int = 1, modifiers: Int = 0) raises:
    if not external_call["moxi_mm_native_pointer", Int32](Int32(phase.value), Float64(point.x), Float64(point.y), Int32(count), Int32(modifiers)):
        raise Error("AppKit mouse injection failed")
    var event = window.poll_event()
    while event.kind != NONE_KIND:
        _ = map.dispatch(event)
        event = window.poll_event()

def point_on(map: MindMapApp, id: Int, y: Float32 = 0.5) raises -> Point:
    var bounds = map.app.component.state.camera.rect(map.app.component.document.world_bounds(id))
    var point = Point(bounds.x + bounds.width / 2, bounds.y + bounds.height * y)
    if not map.app.component.interaction_clip().contains(point) or map.app.component.publication.hit_object(point) != id:
        raise Error(String("Replay topic missing from its visible hit region: ", id, " point ", point.x, " ", point.y))
    return point

def find_topic(map: MindMapApp, text: String) raises -> Int:
    for topic in map.doc.topics:
        if topic.text == text:
            return topic.id
    raise Error(String("Replay topic missing: ", text))

def click(mut map: MindMapApp, mut window: MacOSWindowInstance, id: Int, count: Int = 1, modifiers: Int = 0) raises:
    var point = point_on(map, id)
    mouse(map, window, MousePhase.DOWN, point, count, modifiers)
    mouse(map, window, MousePhase.UP, point, count, modifiers)

def capture_pointer(mut map: MindMapApp, mut window: MacOSWindowInstance, mut paint: MacOSRenderer, mut graph: MacOSCanvasSceneRenderer, path: String) raises:
    render_mindmap(map, paint, graph)
    external_call["moxi_mm_replay_display", NoneType]()
    var file = path
    if not external_call["moxi_mm_capture", Int32](file.as_c_string_span().ptr()):
        raise Error("AppKit pointer evidence capture failed")

def replay_map_pointer(mut map: MindMapApp, mut window: MacOSWindowInstance, mut paint: MacOSRenderer, mut graph: MacOSCanvasSceneRenderer, directory: String) raises:
    var original = encode(map.doc)
    var branch = find_topic(map, "bullet journaling")
    var child = find_topic(map, "tioga")
    var another = find_topic(map, "joplin")
    var target = find_topic(map, "email")
    var start_generation = map.history.generation
    click(map, window, branch)
    if map.focus() != branch or len(map.app.component.state.selected) != 1 or map.mode != MapMode.IDLE:
        raise Error("A branch click must select only the label")
    var child_box = map.app.component.state.camera.rect(map.app.component.document.world_bounds(child))
    var blank = Point(child_box.x - 6, child_box.y + child_box.height / 2)
    if map.app.component.publication.hit_object(blank) >= 0:
        raise Error("Replay blank point overlaps a topic")
    mouse(map, window, MousePhase.DOWN, blank)
    mouse(map, window, MousePhase.UP, blank)
    if map.focus() != branch or not map.app.component.state.is_selected(branch):
        raise Error("A click on blank space lost selection")
    var across = Point(child_box.x + child_box.width / 2, child_box.y + child_box.height * 0.8)
    mouse(map, window, MousePhase.DOWN, blank)
    mouse(map, window, MousePhase.DRAG, across)
    mouse(map, window, MousePhase.UP, across)
    if len(map.app.component.state.selected) != 1 or map.focus() != child or not map.app.component.state.is_selected(child):
        raise Error("Marquee must select only its intersecting topic")
    click(map, window, branch)
    click(map, window, child, 1, MOD_SHIFT)
    if not map.app.component.state.is_selected(branch) or not map.app.component.state.is_selected(child):
        raise Error("Shift-click did not extend selection")
    click(map, window, child, 1, MOD_COMMAND)
    if len(map.app.component.state.selected) != 1 or map.app.component.state.is_selected(child) or not map.app.component.state.is_selected(branch) or map.focus() != branch:
        raise Error("Command-click did not toggle selection")
    click(map, window, child)
    var third = find_topic(map, "vim")
    var middle = find_topic(map, "org")
    click(map, window, third, 1, MOD_SHIFT)
    if len(map.selected()) != 3 or not map.app.component.state.is_selected(middle):
        raise Error("Shift-click must include the visible middle sibling")
    var shorten = Event()
    shorten.kind = KEY_DOWN_KIND
    shorten.key = KEY_UP
    shorten.modifiers = MOD_SHIFT
    _ = map.dispatch(shorten)
    if map.focus() != middle or len(map.selected()) != 2 or not map.app.component.state.is_selected(child):
        raise Error("Shift+Up must contract the clicked range toward its anchor")
    click(map, window, branch)
    var here = point_on(map, branch)
    var jitter = Point(here.x + 2, here.y + 1)
    mouse(map, window, MousePhase.DOWN, here)
    mouse(map, window, MousePhase.DRAG, jitter)
    mouse(map, window, MousePhase.UP, jitter)
    if map.history.generation != start_generation or map.mode != MapMode.IDLE or len(map.app.component.state.selected) != 1:
        raise Error("Sub-threshold jitter must remain a click")
    click(map, window, branch, 2)
    render_mindmap(map, paint, graph)
    if map.mode != MapMode.EDIT or map.edit_id != branch or map.layout.visible != 44:
        raise Error("Double-click must edit the branch with children visible")
    if external_call["moxi_mm_editor_line_count", Int32]() < 1:
        raise Error("Double-click did not focus the native text editor")
    if not external_call["moxi_mm_native_key", Int32](Int32(120), Int32(0)):
        raise Error("Could not type into double-clicked branch")
    var typed = window.poll_event()
    while typed.kind != NONE_KIND:
        _ = map.dispatch(typed)
        typed = window.poll_event()
    var mount = map.app.component.mount_index(branch)
    if "x" not in map.app.component.mounts[mount].child.input.text:
        raise Error("Double-click editor did not receive typing")
    map.finish_edit(True)
    render_mindmap(map, paint, graph)

    click(map, window, child)
    click(map, window, child, 2)
    if map.mode != MapMode.EDIT or map.edit_id != child:
        raise Error("Double-clicking a leaf must open its label editor")
    var cancel = Event()
    cancel.kind = KEY_DOWN_KIND
    cancel.key = KEY_ESCAPE
    _ = map.dispatch(cancel)
    if map.mode != MapMode.IDLE or encode(map.doc) != original:
        raise Error("Cancelling a double-click leaf edit changed the document")

    # Reject a cycle after the pointer has already found a valid destination.
    # A stale last-valid preview must never commit on release.
    here = point_on(map, branch)
    var there = point_on(map, target)
    var invalid = point_on(map, child)
    var generation = map.history.generation
    mouse(map, window, MousePhase.DOWN, here)
    mouse(map, window, MousePhase.DRAG, there)
    if map.mode != MapMode.MOVE or map.destination != target:
        raise Error(String("Drag did not preview target ", target, ": ", map.app.component.state.status))
    mouse(map, window, MousePhase.DRAG, invalid)
    mouse(map, window, MousePhase.UP, invalid)
    if encode(map.doc) != original or map.history.generation != generation or len(map.app.component.state.selected) != 1 or map.focus() != branch:
        raise Error("Cyclic drop changed content, history, or selection")

    here = point_on(map, branch)
    there = point_on(map, target)
    mouse(map, window, MousePhase.DOWN, here)
    mouse(map, window, MousePhase.DRAG, there)
    if map.destination != target:
        raise Error("Expected valid preview before blank drop")
    # No final drag update; AppKit supplies the final position on mouseUp.
    mouse(map, window, MousePhase.UP, blank)
    if encode(map.doc) != original or map.history.generation != generation or map.focus() != branch:
        raise Error("Empty drop committed a stale valid preview")

    # Drag the whole selected forest and inspect the resulting document, history,
    # and restored semantic selection after the shared geometric preview ends.
    click(map, window, child)
    click(map, window, another, 1, MOD_COMMAND)
    here = point_on(map, child)
    there = point_on(map, target)
    mouse(map, window, MousePhase.DOWN, here)
    mouse(map, window, MousePhase.DRAG, there)
    capture_pointer(map, window, paint, graph, directory + "/native-drag-preview.png")
    mouse(map, window, MousePhase.UP, there)
    if map.history.generation != generation + 1 or map.doc.topics[map.doc.at(child)].parent != target or map.doc.topics[map.doc.at(another)].parent != target:
        raise Error("Two-branch drop must reparent both topics in one undo step")
    if len(map.app.component.state.selected) != 2 or not map.app.component.state.is_selected(child) or not map.app.component.state.is_selected(another):
        raise Error("Dropping a forest must retain its two selected roots")
    var tick = Event()
    tick.kind = FRAME_TICK_KIND
    tick.delta_seconds = 0.2
    _ = map.dispatch(tick)
    if map.reflow.active:
        raise Error("Committed neighbors did not settle")
    capture_pointer(map, window, paint, graph, directory + "/native-drag-committed.png")
    map.execute(MapCommand.UNDO)
    if encode(map.doc) != original:
        raise Error("Undo did not restore the dragged forest")
    # The top/bottom quarters request sibling insertion, not adoption. Crossing
    # the root inherits the hovered sibling's side in either direction.
    for bottom in range(2):
        click(map, window, child)
        here = point_on(map, child)
        there = point_on(map, target, Float32(0.9) if bottom else Float32(0.1))
        mouse(map, window, MousePhase.DOWN, here)
        mouse(map, window, MousePhase.DRAG, there)
        mouse(map, window, MousePhase.UP, there)
        var siblings = map.doc.children(map.doc.root)
        var inserted = -1
        for i in range(len(siblings)):
            if siblings[i] == child:
                inserted = i
        var adjacent = inserted - 1 if bottom else inserted + 1
        if inserted < 0 or adjacent < 0 or adjacent >= len(siblings) or siblings[adjacent] != target or map.doc.branch_side(child) != Side.RIGHT:
            raise Error("Edge drop must insert beside email on its right-facing branch")
        map.execute(MapCommand.UNDO)
        if encode(map.doc) != original:
            raise Error("Undo of a sibling drop did not restore the input")

    map.select(map.doc.root)
    print("PASS AppKit clicks, blank miss, marquee, anchored Shift-click and Shift+Up, Command toggle, click jitter, double-click branch typing and leaf edit, drag preview, cyclic/blank drop cancellation, multi-drag commit, sibling slots before/after, root-side inheritance, selection and undo")
