from std.testing import assert_equal, assert_true
from std.sys import argv
from moxi import Point, Rect, SvgSceneRenderer
from graph_app import GraphApp, GraphTools
from graph_io import parse_graph
from graph_snapshot import view_snapshot_json, load_view_snapshot, restore_view_snapshot


def original_json() -> String:
    return '{"nodes":[{"id":"café Ω🌐","group":3},{"id":"peer \\"quoted\\"","group":7},{"id":"far","group":3},{"id":"island","group":2}],"links":[{"source":"café Ω🌐","target":"café Ω🌐"},{"source":"café Ω🌐","target":"peer \\"quoted\\"","value":2.5},{"source":"café Ω🌐","target":"peer \\"quoted\\"","value":4},{"source":"peer \\"quoted\\"","target":"far"}]}'


def fixture() raises -> GraphApp:
    var app = GraphApp(parse_graph(original_json()))
    for _ in range(19):
        _ = app.graph.step()
    app.graph.charge = 143.125
    app.graph.distance = 41.375
    app.graph.pin(0, 13.123456789012345, -17.987654321098765)
    for _ in range(3):
        _ = app.graph.step()
    app.zoom = 1.75
    app.pan = Point(-21.5, 9.125)
    app.select(0)
    app.neighbors_only = True
    app.labels = False
    app.tools = GraphTools.DISPLAY
    app.query.set_text("peer")
    app.query.cursor = 2
    app.query.anchor = 1
    return app^


def write_file(path: String, text: String) raises:
    with open(path, "w") as file:
        file.write(text)


def record(app: GraphApp, path: String) raises:
    write_file(String(path, ".json"), view_snapshot_json(app))
    var bounds = Rect(0, 0, 800, 480)
    var renderer = SvgSceneRenderer(800, 480)
    renderer.render_scene(app.scene(bounds))
    write_file(String(path, ".svg"), renderer.markup())
    # Exercise the restored consumer's visibility and hit targets, headlessly.
    assert_equal(app.visible(0), True)
    assert_equal(app.visible(1), True)
    assert_equal(app.visible(2), False)
    assert_equal(app.visible(3), False)
    assert_equal(app.hit(app.screen(0, bounds), bounds), 0)


def main() raises:
    var args = argv()
    var mode = args[1]
    var root = args[2]
    if mode == "write":
        var app = fixture()
        write_file(String(root, "/saved.json"), view_snapshot_json(app))
        write_file(String(root, "/original.json"), original_json())
        record(app, String(root, "/expected"))
        assert_true(app.graph.step())
        record(app, String(root, "/expected-next"))
        app.find_next()
        write_file(String(root, "/expected-find.json"), view_snapshot_json(app))
        var baseline = GraphApp(parse_graph(original_json()))
        write_file(String(root, "/original-reload.json"), view_snapshot_json(baseline))
        # Paused and empty controls exercise inactive next-step behavior.
        app.graph.paused = True
        write_file(String(root, "/paused.json"), view_snapshot_json(app))
        var empty = GraphApp(parse_graph('{"nodes":[],"links":[]}'))
        empty.neighbors_only = True
        write_file(String(root, "/empty.json"), view_snapshot_json(empty))
        print("writer: moved/pinned graph, solver dynamics, camera, selection, filter saved")
    elif mode == "read":
        var app = load_view_snapshot(String(root, "/saved.json"))
        record(app, String(root, "/restored"))
        assert_true(app.graph.step())
        record(app, String(root, "/restored-next"))
        app.find_next()
        write_file(String(root, "/restored-find.json"), view_snapshot_json(app))
        var paused = load_view_snapshot(String(root, "/paused.json"))
        var paused_before = view_snapshot_json(paused)
        assert_true(not paused.graph.step())
        assert_equal(view_snapshot_json(paused), paused_before)
        var empty = load_view_snapshot(String(root, "/empty.json"))
        assert_true(not empty.graph.step())
        assert_equal(empty.selected, -1)
        assert_equal(len(empty.graph.nodes), 0)
        print("reader: fresh-process scene, hit targets, next step and Find consumed; paused/empty controls pass")
    elif mode == "reject":
        var app = fixture()
        var before = view_snapshot_json(app)
        var text: String
        with open(args[3], "r") as file:
            text = file.read()
        var rejected = False
        try:
            restore_view_snapshot(app, text)
        except:
            rejected = True
        assert_true(rejected)
        assert_equal(view_snapshot_json(app), before)
        print("rejected without replacing open graph: ", args[3])
    else:
        raise Error("Unknown test mode")
