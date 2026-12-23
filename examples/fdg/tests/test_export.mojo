from std.testing import assert_equal, assert_true, assert_almost_equal
from std.sys import argv
from moxi import App, Rect, Point, Color, Scene, Event, PointerEvent, ScrollEvent, KeyEvent
from moxi.event import POINTER_DOWN_KIND, POINTER_MOVE_KIND, POINTER_UP_KIND, KEY_ENTER
from moxi.scene import SCENE_IMAGE, SCENE_LINEAR_GRADIENT, SCENE_LINE, SCENE_TEXT, SCENE_ROUNDED_RECT, SceneCommand
from graph_app import GraphApp, CANVAS, dispatch_graph_event
from graph_export import scene_svg, export_graph, ExportFormat
from layout import Layout, sample_graph

def fixture() raises -> Layout:
    var graph = Layout()
    graph.add_node("café Ω")
    graph.add_node("peer", 1)
    graph.add_node("far", 2)
    graph.add_node("hidden", 3)
    graph.add_node("island", 4)
    graph.add_link("café Ω", "café Ω")
    graph.add_link("café Ω", "peer")
    graph.add_link("café Ω", "peer", 4)
    graph.add_link("peer", "far")
    graph.add_link("hidden", "island")
    for i in range(5):
        graph.nodes[i].x = Float64(i * 65 - 130)
        graph.nodes[i].y = Float64((i % 2) * 100 - 50)
    return graph^

def snapshot(state: GraphApp, bounds: Rect, root: String, phase: String, converted: Bool) raises:
    var live = state.scene(bounds)
    var local_bounds = Rect(0, 0, bounds.width, bounds.height)
    var local = state.scene(local_bounds)
    assert_equal(live.count(), local.count())
    var lines = 0
    var labels = 0
    var nodes = 0
    var metadata = String("bounds ", bounds.x, " ", bounds.y, " ", bounds.width, " ", bounds.height, "\n")
    for i in range(live.count()):
        var a = live.command(i)
        var b = local.command(i)
        assert_equal(a.id, b.id)
        assert_equal(a.kind, b.kind)
        if a.kind == SCENE_LINE:
            lines += 1
            assert_almost_equal(a.point_start.x - bounds.x, b.point_start.x, atol=0.001)
            assert_almost_equal(a.point_start.y - bounds.y, b.point_start.y, atol=0.001)
            assert_almost_equal(a.point_end.x - bounds.x, b.point_end.x, atol=0.001)
            assert_almost_equal(a.point_end.y - bounds.y, b.point_end.y, atol=0.001)
            metadata += String("line ", a.id, " ", b.point_start.x, " ", b.point_start.y, " ", b.point_end.x, " ", b.point_end.y, "\n")
        elif a.kind == SCENE_TEXT or a.kind == SCENE_ROUNDED_RECT:
            assert_almost_equal(a.bounds.x - bounds.x, b.bounds.x, atol=0.001)
            assert_almost_equal(a.bounds.y - bounds.y, b.bounds.y, atol=0.001)
            assert_equal(a.bounds.width, b.bounds.width)
            assert_equal(a.bounds.height, b.bounds.height)
            if a.kind == SCENE_TEXT:
                labels += 1
                assert_equal(a.text, b.text)
                # Native and SVG must use the same typographic anchor/font.
                assert_true(a.text_style.anchored)
                assert_equal(a.text_style.family, "sans-serif")
                assert_equal(a.text_style.size, Float32(14))
                metadata += String("label ", a.id, " ", b.bounds.x, " ", b.bounds.y, " ", b.bounds.width, " ", b.bounds.height, " ", b.text, "\n")
            else:
                nodes += 1
                metadata += String("node ", a.id, " ", b.bounds.x, " ", b.bounds.y, " ", b.bounds.width, " ", b.bounds.height, "\n")
    assert_equal(lines, 5 if state.neighbors_only else 7)
    assert_equal(labels, 2 if state.neighbors_only else 5)
    assert_equal(nodes, labels * 2)
    with open(String(root, "/", phase, ".scene"), "w") as out:
        out.write(metadata)
    var alpha = state.graph.alpha
    var before = scene_svg(local, local_bounds)
    for repeat in range(2):
        var prefix = String(root, "/", phase, "-", repeat)
        export_graph(state, bounds, String(prefix, ".svg"))
        with open(String(prefix, ".svg"), "r") as saved:
            assert_equal(saved.read(), before)
        if converted:
            export_graph(state, bounds, String(prefix, ".png"))
            export_graph(state, bounds, String(prefix, ".pdf"))
        assert_equal(scene_svg(state.scene(local_bounds), local_bounds), before)
        assert_equal(state.graph.alpha, alpha)
    print("PASS snapshot ", phase, ": nodes=", labels, " lines=", lines)

def replay(root: String, converted: Bool) raises:
    var app = App[GraphApp](GraphApp(fixture()), Rect(0, 0, 1000, 760))
    var bounds = app.view.bounds_for(CANVAS)
    app.component.fit(bounds)
    snapshot(app.component, bounds, root, "initial", converted)
    var corner = Point(bounds.x + 10, bounds.y + 10)
    assert_equal(app.component.hit(corner, bounds), -1)
    var old_pan = app.component.pan
    _ = app.dispatch(Event(PointerEvent(POINTER_DOWN_KIND, corner)))
    _ = app.dispatch(Event(PointerEvent(POINTER_MOVE_KIND, Point(corner.x + 25, corner.y + 18))))
    _ = app.dispatch(Event(PointerEvent(POINTER_UP_KIND, corner)))
    assert_almost_equal(app.component.pan.x, old_pan.x + 25, atol=0.001)
    assert_almost_equal(app.component.pan.y, old_pan.y + 18, atol=0.001)
    snapshot(app.component, bounds, root, "pan", converted)
    var anchor = Point(bounds.x + bounds.width * 0.5, bounds.y + bounds.height * 0.5)
    var old_zoom = app.component.zoom
    _ = app.dispatch(Event(ScrollEvent(anchor, Point(0, -4))))
    assert_true(app.component.zoom < old_zoom)
    snapshot(app.component, bounds, root, "zoom", converted)
    var p = app.component.screen(0, bounds)
    _ = app.dispatch(Event(PointerEvent(POINTER_DOWN_KIND, p)))
    _ = app.dispatch(Event(PointerEvent(POINTER_UP_KIND, p)))
    assert_equal(app.component.selected, 0)
    snapshot(app.component, bounds, root, "selected", converted)
    _ = dispatch_graph_event(app, Event(KeyEvent(KEY_ENTER)))
    assert_true(app.component.neighbors_only)
    snapshot(app.component, bounds, root, "neighbors", converted)
    _ = app.resize(Rect(0, 0, 880, 620))
    bounds = app.view.bounds_for(CANVAS)
    assert_equal(app.component.selected, 0)
    assert_true(app.component.neighbors_only)
    snapshot(app.component, bounds, root, "resized", converted)

def main() raises:
    var args = argv()
    var converted = len(args) == 3 and args[2] == "--converted"
    if (len(args) != 2 and not converted) or not args[1]:
        raise Error("Pass a private directory for the export fixtures")
    var root = args[1]
    var state = GraphApp(sample_graph())
    var bounds = Rect(0, 0, 700, 450)
    state.fit(bounds)
    state.query.set_text("node-12")
    state.find_next()
    state.neighbors_only = True
    var original_x = state.graph.nodes[0].x
    var original_zoom = state.zoom
    export_graph(state, bounds, String(root, "/state.svg"))
    assert_equal(state.selected, 12)
    assert_true(state.neighbors_only)
    assert_equal(state.zoom, original_zoom)
    assert_equal(state.graph.nodes[0].x, original_x)
    var rejected = False
    try:
        var format = ExportFormat("no.jpg")
    except:
        rejected = True
    assert_true(rejected)
    for index in range(2):
        var kind = SCENE_IMAGE if index == 0 else SCENE_LINEAR_GRADIENT
        var scene = Scene()
        var command = SceneCommand(kind, 1, bounds, Color(1, 0, 0, 1))
        command.kind = kind
        scene.commands.append(command)
        rejected = False
        try:
            _ = scene_svg(scene, bounds)
        except:
            rejected = True
        assert_true(rejected)
    export_graph(state, bounds, String(root, "/recovery.svg"))
    replay(root, converted)
    print("Export: live state preserved; unsupported format/image/gradient rejected; recovery passed")
