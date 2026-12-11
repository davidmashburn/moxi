"""Real AppKit input loop and deterministic replay through the same public controller."""
from std.ffi import external_call
from std.collections import List
from std.sys import argv
from std.time import perf_counter_ns
from moxi import Event, WindowConfig, Point, Rect
from moxi.event import *
from moxi.macos import MacOSRenderer, MacOSCanvasSceneRenderer, MacOSClipboard
from moxi.native_instance import MacOSWindowInstance
from moxi_canvas import CanvasCommand
from moxi_canvas.native import clip_scene
from moxi_mindmap.branch_theme import BranchTheme
from moxi_mindmap.native import render_mindmap, measure_native_label
from mindmap_pointer_replay import replay_map_pointer, mouse, MousePhase, click
from moxi_canvas.surface import SEARCH_ROW_BASE
from moxi_canvas.geometry import overlaps
from moxi_mindmap.application import MindMapApp, MapMode
from moxi_mindmap.reflow import MotionPolicy
from moxi_mindmap.commands import MapCommand
from moxi_mindmap.model import MindMapDocument
from moxi_mindmap.history import MapHistory
from moxi_mindmap.codec import encode
from moxi_mindmap.storage import LocalFile, LocalSession, import_mm, choose_file, destination_file
from moxi_mindmap.fixtures import useful_map, large_map, uneven_dense_map


def key(mut map: MindMapApp, code: Int, modifiers: Int = 0):
    var event = Event()
    event.kind = KEY_DOWN_KIND
    event.key = code
    event.modifiers = modifiers
    _ = map.dispatch(event)

def text(mut map: MindMapApp, value: String):
    var event = Event()
    event.kind = TEXT_INPUT_KIND
    event.text = value
    _ = map.dispatch(event)

def keyboard_destination(mut map: MindMapApp) raises:
    key(map, KEY_F6)
    key(map, KEY_ENTER)
    if map.mode != MapMode.PALETTE:
        raise Error("Keyboard toolbar could not open Commands")
    text(map, "Move branch")
    key(map, KEY_ENTER)
    text(map, "Research")
    key(map, KEY_ENTER)
    if map.mode != MapMode.MOVE or map.destination != 2:
        raise Error("Keyboard searchable destination unavailable")

def capture(mut map: MindMapApp, mut window: MacOSWindowInstance, mut paint: MacOSRenderer, mut graph: MacOSCanvasSceneRenderer, path: String) raises:
    window.activate()
    render_mindmap(map, paint, graph)
    external_call["moxi_mm_replay_display", NoneType]()
    var file = path
    if external_call["moxi_mm_capture", Int32](file.as_c_string_span().ptr()) != 1:
        raise Error("AppKit content-view capture failed")
    print("offscreen-render", file, "ordinary_commands", map.app.paint().count(), "visible_topics", map.layout.visible)

def assert_reflow_clear(map: MindMapApp) raises:
    var branch = map.app.component.document.world_bounds(5)
    var destination = map.reflow.target.world_bounds(5)
    if branch.x != destination.x or branch.y != destination.y:
        raise Error("Native replay moved branch lagged behind its destination")
    for item in map.app.component.document.objects:
        if item.id != 5 and not item.hidden and overlaps(branch, item.bounds):
            raise Error("Native replay reflow neighbor obscures the committed moved branch")

def terminal_midpoint(map: MindMapApp, id: Int) raises -> Point:
    for edge in map.app.component.publication.edges:
        if edge.id == id:
            var last = len(edge.points) - 1
            return Point((edge.points[last - 1].x + edge.points[last].x) / 2, edge.points[last].y)
    raise Error("Dense terminal is missing from publication")

def replay_dense_hits(mut map: MindMapApp, mut window: MacOSWindowInstance, mut paint: MacOSRenderer, mut graph: MacOSCanvasSceneRenderer, path: String) raises:
    var failures = 0
    var slide = 14
    for zoom in List[Float64]([1.0, 0.5]):
        for id in List[Int]([7, 15]):
            map = MindMapApp(uneven_dense_map())
            map.app.component.state.camera.zoom = zoom
            map.app.rebuild_localized()
            var point = terminal_midpoint(map, id)
            var clip = map.app.component.interaction_clip()
            map.app.component.state.camera.pan(clip.x + clip.width / 2 - point.x, clip.y + clip.height / 2 - point.y)
            map.app.rebuild_localized()
            point = terminal_midpoint(map, id)
            var snapshot = map.app.component.publication
            if snapshot.hit_port(point) >= 0 or snapshot.hit_object(point) >= 0:
                raise Error("Native terminal midpoint must remain outside higher-priority ports/objects")
            window.activate()
            render_mindmap(map, paint, graph)
            window.pump()
            # Construct AppKit mouse events, traverse the native view handlers and
            # drain the same native event queue used by the ordinary main loop.
            if external_call["moxi_mm_native_click", Int32](Float64(point.x), Float64(point.y)) != 1:
                raise Error("Native mouse event delivery failed")
            var event = window.poll_event()
            var downs = 0
            var ups = 0
            while event.kind != NONE_KIND:
                downs += Int(event.kind == POINTER_DOWN_KIND)
                ups += Int(event.kind == POINTER_UP_KIND)
                _ = map.dispatch(event)
                event = window.poll_event()
            var selected = map.app.component.state.selected_edge
            print("native dense terminal zoom", zoom, "expected", id, "selected", selected, "downs", downs, "ups", ups)
            if downs != 1 or ups != 1 or selected != id:
                failures += 1
            var suffix = "-dense-left-" if id == 7 else "-dense-right-"
            var scale = "1x" if zoom == 1 else "half"
            capture(map, window, paint, graph, String(path, "/", slide, suffix, scale, ".png"))
            slide += 1
    if failures:
        raise Error(String("Native dense terminal selection failures: ", failures))
    print("PASS native dense terminal selection on both sides at zoom 1/0.5")

def replay(mut map: MindMapApp, mut window: MacOSWindowInstance, mut paint: MacOSRenderer, mut graph: MacOSCanvasSceneRenderer, path: String) raises:
    capture(map, window, paint, graph, path + "/01-initial.png")
    map.select(4)
    # Traverse the real AppKit keyDown -> native event queue boundary for F2.
    _ = external_call["moxi_mm_native_key", Int32](Int32(0xF705), Int32(0))
    var event = window.poll_event()
    while event.kind != NONE_KIND:
        _ = map.dispatch(event)
        event = window.poll_event()
    if map.mode != MapMode.EDIT:
        raise Error("AppKit F2 did not enter the ordinary editor")
    text(map, " · 한국어 עברית 🙂")
    capture(map, window, paint, graph, path + "/02-mixed-edit.png")
    key(map, KEY_ENTER)
    map.select(2)
    key(map, KEY_SPACE)
    map.execute(MapCommand.FIND)
    text(map, "العربية")
    capture(map, window, paint, graph, path + "/03-fold-search.png")
    key(map, KEY_ENTER)
    map.select(5)
    var before = encode(map.doc)
    keyboard_destination(map)
    capture(map, window, paint, graph, path + "/04-reparent-preview.png")
    key(map, KEY_ESCAPE)
    if encode(map.doc) != before:
        raise Error("Replay cancellation changed content")
    capture(map, window, paint, graph, path + "/05-cancel.png")
    keyboard_destination(map)
    key(map, KEY_ENTER)
    assert_reflow_clear(map)
    capture(map, window, paint, graph, path + "/06a-reflow-start.png")
    var tick = Event()
    tick.kind = FRAME_TICK_KIND
    tick.delta_seconds = 0.09
    _ = map.dispatch(tick)
    assert_reflow_clear(map)
    capture(map, window, paint, graph, path + "/06b-reflow-middle.png")
    _ = map.dispatch(tick)
    if map.reflow.active:
        raise Error("Neighbor animation did not settle")
    capture(map, window, paint, graph, path + "/06-reparent-result.png")
    map.execute(MapCommand.UNDO)
    capture(map, window, paint, graph, path + "/07-undo.png")
    map.set_motion_policy(MotionPolicy.REDUCED)
    map.select(5)
    keyboard_destination(map)
    key(map, KEY_ENTER)
    if map.reflow.active:
        raise Error("Reduced-motion replay animated")
    capture(map, window, paint, graph, path + "/07b-reduced-motion.png")
    map.execute(MapCommand.UNDO)
    map.set_motion_policy(MotionPolicy.NEIGHBORS)
    # Actual public pointer events hit the displayed topic header and destination.
    map.select(5)
    var source = map.app.component.state.camera.rect(map.app.component.document.world_bounds(5))
    var target = map.app.component.state.camera.rect(map.app.component.document.world_bounds(6))
    var pointer = Event()
    pointer.kind = POINTER_DOWN_KIND
    pointer.position = Point(source.x + 25, source.y + 5)
    pointer.buttons = 1
    pointer.pointer_id = 7
    _ = map.dispatch(pointer)
    pointer.kind = POINTER_MOVE_KIND
    pointer.position = Point(target.x + target.width / 2, target.y + target.height / 2)
    _ = map.dispatch(pointer)
    if map.destination != 6:
        raise Error("Native replay pointer destination missing")
    capture(map, window, paint, graph, path + "/08a-pointer-preview.png")
    pointer.kind = POINTER_CANCEL_KIND
    _ = map.dispatch(pointer)
    if encode(map.doc) != before:
        raise Error("Pointer capture loss changed content")
    capture(map, window, paint, graph, path + "/08a-pointer-cancel.png")
    pointer.kind = POINTER_DOWN_KIND
    pointer.position = Point(source.x + 25, source.y + 5)
    _ = map.dispatch(pointer)
    pointer.kind = POINTER_MOVE_KIND
    pointer.position = Point(target.x + target.width / 2, target.y + target.height / 2)
    _ = map.dispatch(pointer)
    pointer.kind = POINTER_UP_KIND
    _ = map.dispatch(pointer)
    if map.doc.topics[map.doc.at(5)].parent != 6:
        raise Error("Native replay pointer reparent failed")
    tick.delta_seconds = 0.18
    _ = map.dispatch(tick)
    capture(map, window, paint, graph, path + "/08b-pointer-result.png")
    map.execute(MapCommand.UNDO)
    capture(map, window, paint, graph, path + "/08c-pointer-undo.png")
    map.select(4)
    map.execute(MapCommand.SIDE)
    map.execute(MapCommand.SPACE_MORE)
    map.execute(MapCommand.FIT)
    capture(map, window, paint, graph, path + "/08-side-spacing.png")
    map.select(2)
    map.select(6, True)
    map.execute(MapCommand.CONNECT)
    map.execute(MapCommand.OUTLINE)
    capture(map, window, paint, graph, path + "/09-crosslink-outline.png")
    key(map, KEY_ESCAPE)
    var file = LocalFile(String("/tmp/moxi-d04-replay-", perf_counter_ns(), ".moxi"))
    file.save(map.doc)
    print("recovery_fixture", file.path)
    map.select(4)
    map.execute(MapCommand.EDIT)
    text(map, " · recovered draft")
    key(map, KEY_ENTER)
    file.save(map.doc, True)
    map.doc = file.load(True)
    map.history = MapHistory(map.doc)
    map.sync()
    map.status(file.report)
    capture(map, window, paint, graph, path + "/10-save-recovery.png")
    var imported = import_mm("tests/mindmap/fixtures/loss.mm")
    map = MindMapApp(imported[0])
    map.show_report(imported[1])
    capture(map, window, paint, graph, path + "/11-import-loss.png")
    key(map, KEY_ESCAPE)
    map = MindMapApp(large_map(1000, True))
    map.status("1,000 topics; folded root, one visible topic. Native expanded capacity is NOT accepted.")
    capture(map, window, paint, graph, path + "/12-large-folded.png")
    map = MindMapApp(large_map(1000))
    capture(map, window, paint, graph, path + "/13-large-expanded.png")
    replay_dense_hits(map, window, paint, graph, path)
    print("PASS native AppKit F2 queue + public input replay, semantic cancel/undo, disk recovery and bounded import")

def benchmark_input(mut window: MacOSWindowInstance, mut paint: MacOSRenderer, mut graph: MacOSCanvasSceneRenderer) raises:
    var doc = large_map(1000)
    for id in range(2, 1000, 40):
        doc.connect(id, id + 1, "Related")
    var map = MindMapApp(doc)
    map.select(501)
    var edges = clip_scene(map.app.component.edge_scene(), map.app.root_bounds)
    print("viewport_ordinary_commands", map.app.paint().count(), "clipped_edge_commands", edges.count())
    var samples = List[Float64]()
    var cpu_samples = List[Float64]()
    for trial in range(25):
        key(map, KEY_F2)
        var before = map.editor_text(map.app.component.mount_index(501))
        render_mindmap(map, paint, graph)
        window.pump()
        var start = perf_counter_ns()
        var cpu_start = external_call["moxi_mm_thread_cpu_ns", UInt64]()
        text(map, "語")
        render_mindmap(map, paint, graph)
        var cpu_elapsed = external_call["moxi_mm_thread_cpu_ns", UInt64]() - cpu_start
        var elapsed = Float64(perf_counter_ns() - start) / 1e6
        if trial >= 4:
            samples.append(elapsed)
            cpu_samples.append(Float64(cpu_elapsed) / 1e6)
        key(map, KEY_ENTER)
        if map.doc.topics[map.doc.at(501)].text != before + "語":
            raise Error("Benchmark input did not commit to the selected topic")
        map.execute(MapCommand.UNDO)
        if map.doc.topics[map.doc.at(501)].text != before:
            raise Error("Benchmark undo did not restore text")
        map.select(501)
    print("native text event through AppKit submission, 1000 expanded topics, 25 crosslinks, 4 warmups, 21 samples")
    report_samples("main_thread_cpu", cpu_samples)
    report_samples("elapsed", samples)

def report_samples(label: String, mut samples: List[Float64]):
    for i in range(1, len(samples)):
        var value = samples[i]
        var j = i
        while j > 0 and value < samples[j - 1]:
            samples[j] = samples[j - 1]
            j -= 1
        samples[j] = value
    print(label, "p50_ms", samples[10], "p95_ms", samples[19], "p99_max_ms", samples[20])

def native_key(mut map: MindMapApp, mut window: MacOSWindowInstance, mut paint: MacOSRenderer, mut graph: MacOSCanvasSceneRenderer, code: Int, modifiers: Int = 0) raises:
    """Construct one AppKit keyDown, then consume the same queue as the live loop."""
    if external_call["moxi_mm_native_key", Int32](Int32(code), Int32(modifiers)) != 1:
        raise Error("Native mind map window unavailable")
    var event = window.poll_event()
    while event.kind != NONE_KIND:
        _ = map.dispatch(event)
        event = window.poll_event()
    render_mindmap(map, paint, graph)
    external_call["moxi_mm_replay_display", NoneType]()
    print("key", code, "modifiers", modifiers, "focus", map.focus(), "mode", map.mode.value, "visible", map.layout.visible, "status", map.app.component.state.status)


def replay_ideas(mut map: MindMapApp, mut window: MacOSWindowInstance, mut paint: MacOSRenderer, mut graph: MacOSCanvasSceneRenderer, path: String) raises:
    ref camera = map.app.component.state.camera
    var origin = camera.point(Point(0, 0))
    print("reference transform in window points", origin.x, origin.y, camera.zoom)
    capture(map, window, paint, graph, path + "/native-map.png")
    if map.layout.visible != 44:
        raise Error("Expected all 44 topics on entry")
    native_key(map, window, paint, graph, 0xF703)  # NSRightArrowFunctionKey
    if map.doc.topics[map.doc.at(map.focus())].text != "Mind Mapping":
        raise Error("Right from the root must reach the first right branch")
    native_key(map, window, paint, graph, 32)
    if map.layout.visible != 42:
        raise Error("Folding Mind Mapping should hide its two children")
    capture(map, window, paint, graph, path + "/native-folded.png")
    native_key(map, window, paint, graph, 32)
    native_key(map, window, paint, graph, 0xF703)
    var leaf = map.focus()
    if map.doc.topics[map.doc.at(leaf)].text != "Freemind":
        raise Error("Unfold and Right should reach Freemind")
    native_key(map, window, paint, graph, 0xF701)
    native_key(map, window, paint, graph, 0xF701)
    if map.doc.topics[map.doc.at(map.focus())].text != "Online/Connected":
        raise Error("Down should cross from Freeplane to the first calendaring child")
    native_key(map, window, paint, graph, 0xF700)
    native_key(map, window, paint, graph, 0xF700)
    if map.focus() != leaf:
        raise Error("Up should cross the same boundary and return to Freemind")
    var before_camera = map.app.component.state.camera
    var before_box = map.app.component.document.world_bounds(leaf)
    capture(map, window, paint, graph, path + "/native-before-edit.png")
    native_key(map, window, paint, graph, 0xF705)  # NSF2FunctionKey
    if map.mode != MapMode.EDIT:
        raise Error("F2 did not focus the label editor")
    var opened = map.app.component.document.world_bounds(leaf)
    if opened.x != before_box.x or opened.y != before_box.y or opened.width != before_box.width or opened.height != before_box.height:
        raise Error("Opening label editor changed topic geometry")
    capture(map, window, paint, graph, path + "/native-editor.png")
    native_key(map, window, paint, graph, 97, MOD_COMMAND)
    native_key(map, window, paint, graph, 120)
    var draft = map.app.component.document.world_bounds(leaf)
    if draft.width >= before_box.width or before_camera.x != camera.x or before_camera.y != camera.y or before_camera.zoom != camera.zoom:
        raise Error(String("Replacement should shrink and preserve camera. Width ", before_box.width, " -> ", draft.width, ", camera ", before_camera.x, ",", before_camera.y, " -> ", camera.x, ",", camera.y, ", text [", map.editor_text(map.app.component.mount_index(leaf)), "]"))
    capture(map, window, paint, graph, path + "/native-typing.png")
    native_key(map, window, paint, graph, 13)
    if map.doc.topics[map.doc.at(leaf)].text != "x" or map.mode != MapMode.IDLE:
        raise Error(String("Select all, replace, Return produced label [", map.doc.topics[map.doc.at(leaf)].text, "]"))
    native_key(map, window, paint, graph, 122, MOD_COMMAND)
    if map.doc.topics[map.doc.at(leaf)].text != "Freemind":
        raise Error("Command+Z did not restore label")
    native_key(map, window, paint, graph, 0xF705)
    native_key(map, window, paint, graph, 97, MOD_COMMAND)
    native_key(map, window, paint, graph, 120)
    native_key(map, window, paint, graph, 97, MOD_COMMAND)
    for i in range(12):
        native_key(map, window, paint, graph, 87)
    if external_call["moxi_mm_editor_line_count", Int32]() != 1:
        raise Error("Wide-glyph word wrapped in the live NSTextView")
    capture(map, window, paint, graph, path + "/native-wide-word.png")
    native_key(map, window, paint, graph, 97, MOD_COMMAND)
    native_key(map, window, paint, graph, 120)
    native_key(map, window, paint, graph, 13, MOD_SHIFT)
    native_key(map, window, paint, graph, 121)
    if map.mode != MapMode.EDIT or map.editor_text(map.app.component.mount_index(leaf)) != "x\ny":
        raise Error("Shift+Return should retain both lines in the open editor")
    native_key(map, window, paint, graph, 27)
    if map.doc.topics[map.doc.at(leaf)].text != "Freemind":
        raise Error("Escape should discard multiline edits")
    click(map, window, map.doc.root)
    native_key(map, window, paint, graph, 0xF705)
    native_key(map, window, paint, graph, 97, MOD_COMMAND)
    native_key(map, window, paint, graph, 120)
    native_key(map, window, paint, graph, 13, MOD_SHIFT)
    native_key(map, window, paint, graph, 121)
    var root_box = map.app.component.document.world_bounds(map.doc.root)
    var root_style = map.layout.theme.placements[map.doc.root]
    if map.app.component.inline_offset.x != root_style.inset_x or root_box.width <= 2 * root_style.inset_x:
        raise Error("Renaming the root lost the oval's horizontal text padding")
    click(map, window, leaf)
    if map.mode != MapMode.IDLE or map.focus() != leaf or map.doc.topics[map.doc.at(map.doc.root)].text != "x\ny":
        raise Error("Clicking another label should commit both lines and select the clicked topic")
    capture(map, window, paint, graph, path + "/native-renamed-root.png")
    click(map, window, map.doc.root)
    native_key(map, window, paint, graph, 0xF705)
    if map.editor_text(map.app.component.mount_index(map.doc.root)) != "x\ny":
        raise Error("Reopening a multiline label lost its second line")
    native_key(map, window, paint, graph, 27)
    native_key(map, window, paint, graph, 122, MOD_COMMAND)
    if map.doc.topics[map.doc.at(map.doc.root)].text != "19 Days Ideas":
        raise Error("Undo after reopening and cancelling lost the original root")
    click(map, window, leaf)
    native_key(map, window, paint, graph, 9)
    if map.mode != MapMode.EDIT or len(map.doc.topics) != 45:
        raise Error("Tab did not start a provisional child")
    native_key(map, window, paint, graph, 121)
    native_key(map, window, paint, graph, 27)
    if map.focus() != leaf or map.mode != MapMode.IDLE or len(map.doc.topics) != 44:
        raise Error("Escape did not cancel child and refocus its origin")
    native_key(map, window, paint, graph, 13)
    native_key(map, window, paint, graph, 122)
    native_key(map, window, paint, graph, 13)
    var new_id = map.focus()
    if map.doc.topics[map.doc.at(new_id)].text != "z" or map.doc.topics[map.doc.at(new_id)].parent != map.doc.topics[map.doc.at(leaf)].parent:
        raise Error("Enter, type, Return failed to create a sibling")
    native_key(map, window, paint, graph, 122, MOD_COMMAND)
    if map.doc.contains(new_id) or map.layout.visible != 44:
        raise Error("Undo did not remove the committed sibling")
    native_key(map, window, paint, graph, 27)
    native_key(map, window, paint, graph, 0xF702)  # NSLeftArrowFunctionKey
    var first_left = map.focus()
    native_key(map, window, paint, graph, 0xF701, MOD_SHIFT)  # NSDownArrowFunctionKey
    var second_left = map.focus()
    if len(map.selected()) != 2 or map.doc.topics[map.doc.at(second_left)].text != "note-taking":
        raise Error("Shift+Down should extend to the second left branch")
    native_key(map, window, paint, graph, 0xF700, MOD_SHIFT)
    if map.focus() != first_left or len(map.selected()) != 1:
        raise Error("Shift+Up should contract the selection")
    native_key(map, window, paint, graph, 0xF701)
    native_key(map, window, paint, graph, 0xF702, MOD_COMMAND)
    if map.doc.topics[map.doc.at(second_left)].parent != first_left:
        raise Error("Command+Left should indent a left-side branch")
    native_key(map, window, paint, graph, 122, MOD_COMMAND)
    if map.doc.topics[map.doc.at(second_left)].parent != map.doc.root:
        raise Error("Undo should restore the original parent")
    print("PASS AppKit Shift selection growth and contraction, left-side indent and undo")
    print("PASS AppKit right, fold, unfold, descend, F2, select-all, replace, commit, undo, Tab, type, cancel, restore selection, sibling, undo")


def open_document(mut map: MindMapApp, doc: MindMapDocument, presentation: BranchTheme) raises:
    var opened = MindMapApp(doc)
    opened.layout.theme = presentation
    opened.layout.theme.enabled = True
    opened.layout.theme.measure_label = measure_native_label
    if not opened.layout.theme.matches_structure(doc):
        opened.layout.theme.placements.clear()
    _ = opened.app.resize(map.app.root_bounds)
    opened.sync()
    opened.execute(MapCommand.FIT)
    map = opened^


def main() raises:
    var args = argv()
    var map = MindMapApp(useful_map())
    var argument = 1
    if len(args) > 2 and args[1] == "--document":
        var source = LocalFile(args[2])
        map = MindMapApp(source.load())
        argument = 3
    if len(args) >= argument + 2 and args[argument] == "--theme":
        map.layout.theme = BranchTheme.load(args[argument + 1])
        map.layout.theme.measure_label = measure_native_label
        map.sync()
        map.execute(MapCommand.FIT)
        argument += 2
    var window = MacOSWindowInstance()
    window.open(WindowConfig("Moxi · Mind map", 1180, 820))
    var paint = MacOSRenderer()
    var graph = MacOSCanvasSceneRenderer()
    if argument + 2 == len(args) and args[argument] == "--replay-ideas":
        if not external_call["moxi_mm_visible_window", Int32]():
            raise Error("Initial window title bar or center lies outside usable screen")
        replay_ideas(map, window, paint, graph, args[argument + 1])
        replay_map_pointer(map, window, paint, graph, args[argument + 1])
        map.execute(MapCommand.FIND)
        text(map, "absent-search-term")
        var empty_message = False
        for node in map.app.view.children:
            if "No matches" in node.text:
                empty_message = True
        if len(map.results) or not empty_message:
            raise Error("Empty search did not show feedback")
        key(map, KEY_ENTER)
        if map.mode != MapMode.FIND:
            raise Error("Return accepted an empty result")
        key(map, KEY_ESCAPE)
        map.execute(MapCommand.FIND)
        text(map, "vim")
        external_call["moxi_mm_replay_resize", NoneType](Int32(800), Int32(600))
        window.wait(0)
        var resize_event = window.poll_event()
        while resize_event.kind != NONE_KIND:
            _ = map.dispatch(resize_event)
            resize_event = window.poll_event()
        if map.app.root_bounds.width != 800 or map.app.root_bounds.height != 600 or map.query.text != "vim":
            raise Error("Resizing with Find open lost the viewport or query")
        capture(map, window, paint, graph, args[argument + 1] + "/native-find-resized.png")
        key(map, KEY_ENTER)
        if map.doc.topics[map.doc.at(map.app.component.state.focus)].text != "vim":
            raise Error("Find result unavailable after resizing")
        print("PASS native window resized to 800x600 while finding vim, then Return selected vim")
        map.execute(MapCommand.FIND)
        text(map, "vim")
        var second = map.results[1]
        var row = map.app.view.bounds_for(SEARCH_ROW_BASE + 1)
        var click_at = Point(row.x + 35, row.y + row.height / 2)
        mouse(map, window, MousePhase.DOWN, click_at)
        mouse(map, window, MousePhase.UP, Point(row.x - 10, click_at.y))
        if map.mode != MapMode.FIND:
            raise Error("Releasing outside a search row activated it")
        mouse(map, window, MousePhase.DOWN, click_at)
        mouse(map, window, MousePhase.UP, click_at)
        if map.mode != MapMode.IDLE or map.focus() != second:
            raise Error("Clicking the second vim path failed to select its topic")
        print("PASS AppKit mouse release outside result cancels, clicking the second vim selects its exact ID")
        var button = map.app.view.bounds_for(map.app.component.toolbar_target(CanvasCommand(MapCommand.OPEN.value)))
        var open_at = Point(button.x + button.width / 2, button.y + button.height / 2)
        mouse(map, window, MousePhase.DOWN, open_at)
        mouse(map, window, MousePhase.UP, open_at)
        if map.pending != MapCommand.OPEN:
            raise Error("Open toolbar click did not request the file chooser")
        var presentation = map.layout.theme
        var file = LocalFile(args[2])
        open_document(map, file.load(), presentation)
        if not map.layout.theme.matches_structure(map.doc):
            raise Error("Reopening reference lost authored layout")
        open_document(map, useful_map(), presentation)
        if not map.layout.theme.enabled or len(map.layout.theme.placements):
            raise Error("Opening unrelated map lost style or inherited reference positions")
        for topic in map.doc.topics:
            var box = map.app.component.state.camera.rect(map.layout.boxes[topic.id])
            var viewport = map.app.component.state.camera.viewport
            if not viewport.contains(Point(box.x, box.y)) or not viewport.contains(Point(box.x + box.width, box.y + box.height)):
                raise Error(String("Opened map clipped topic ", topic.id))
        capture(map, window, paint, graph, args[argument + 1] + "/native-open.png")
        print("PASS Open toolbar click, reopened fixture, unrelated document with active theme")
        window.close()
        return
    if argument + 2 == len(args) and args[argument] == "--snapshot":
        capture(map, window, paint, graph, args[argument + 1])
        window.close()
        return
    if len(args) == 2 and args[1] == "--benchmark-input":
        benchmark_input(window, paint, graph)
        window.close()
        return
    if len(args) == 3 and args[1] == "--capture":
        replay(map, window, paint, graph, args[2])
        window.close()
        return
    if argument != len(args):
        raise Error("Usage: moxi-mindmap [--document FILE] [--theme FILE] [--snapshot PNG | --replay-ideas DIRECTORY]")
    var presentation = map.layout.theme
    var storage = LocalSession(map.history.generation)
    var clipboard = MacOSClipboard()
    window.activate()
    render_mindmap(map, paint, graph)
    map.set_motion_policy(MotionPolicy.REDUCED if external_call["moxi_mm_reduced_motion", Int32]() else MotionPolicy.NEIGHBORS)
    var prior_tick = perf_counter_ns()
    while window.is_open():
        window.pump()
        var motion = MotionPolicy.REDUCED if external_call["moxi_mm_reduced_motion", Int32]() else MotionPolicy.NEIGHBORS
        var changed = motion != map.reflow.policy
        map.set_motion_policy(motion)
        var event = window.poll_event()
        while event.kind != NONE_KIND:
            var editing = map.mode == MapMode.EDIT
            if editing and map.app.is_clipboard_command(event) and event.key == KEY_V:
                map.app.set_clipboard(clipboard.paste())
            changed = map.dispatch(event) or changed
            if editing and map.app.is_clipboard_command(event) and (event.key == KEY_C or event.key == KEY_X):
                clipboard.copy(map.app.clipboard_text())
            event = window.poll_event()
        var pending = map.pending
        map.pending = MapCommand.NONE
        try:
            if pending == MapCommand.SAVE or pending == MapCommand.SAVE_AS:
                if pending == MapCommand.SAVE_AS or storage.file.path == "":
                    var candidate = destination_file(choose_file(True))
                    storage.save_as(map.doc, map.history.generation, candidate^)
                else:
                    storage.save(map.doc, map.history.generation)
                map.status(storage.file.report)
                changed = True
            elif pending == MapCommand.NEW or pending == MapCommand.OPEN or pending == MapCommand.IMPORT or pending == MapCommand.RECOVER:
                if storage.saved_generation != map.history.generation:
                    raise Error("Save the current map before replacing it")
                if pending == MapCommand.NEW:
                    map = MindMapApp(MindMapDocument())
                    storage.file = LocalFile()
                elif pending == MapCommand.IMPORT:
                    var imported = import_mm(choose_file(False))
                    map = MindMapApp(imported[0])
                    map.show_report(imported[1])
                    storage.file = LocalFile()
                else:
                    var incoming = LocalFile(choose_file(False, pending == MapCommand.RECOVER))
                    var doc = incoming.load(pending == MapCommand.RECOVER)
                    open_document(map, doc, presentation)
                    storage.file = incoming^
                    map.status(storage.file.report)
                storage.saved_generation = -1 if pending == MapCommand.IMPORT or pending == MapCommand.RECOVER else map.history.generation
                storage.recovered_generation = -1
                storage.draft = LocalFile()
                changed = True
        except error:
            map.status(String(error))
            changed = True
        # Recovery still runs after a cancelled chooser or failed explicit save.
        try:
            var warning = storage.recover(map.doc, map.history.generation)
            if warning != "":
                map.status(warning)
                changed = True
        except error:
            map.status(String(error))
            changed = True
        var tick = Event()
        tick.kind = FRAME_TICK_KIND
        var now = perf_counter_ns()
        tick.delta_seconds = Float32(Float64(now - prior_tick) / 1_000_000_000)
        prior_tick = now
        changed = map.dispatch(tick) or changed
        if changed:
            window.activate()
            render_mindmap(map, paint, graph)
        window.wait(1.0 / 60)
    window.close()
