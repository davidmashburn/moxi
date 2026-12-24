"""Spatial/path/cancellation checks independent of native input delivery."""
from std.collections import List
from moxi import Rect, Point
from moxi_canvas import *
from moxi_canvas.geometry import GeometryCache
from moxi_canvas.index import SpatialIndex
from moxi_canvas.native import clip_scene
from moxi.scene import Scene
from moxi.style import Color
from canvas_demo.fixtures import freeform_graph, rich_probe
from moxi_canvas.surface import ID_STRIDE
from canvas_edge_hits import check_edge_hits

def check(value: Bool, message: String) raises:
    if not value:
        raise Error(message)

def check_cell_updates() raises:
    var index = SpatialIndex()
    index.update(7, Rect(-12, -4, 16, 12))
    var writes = index.writes
    index.update(7, Rect(-11, -3, 16, 12))
    check(index.writes == writes + 1 and index.bounds[7].x == -11, "same cells update exact bounds once")
    for x in [-1, 1]:
        for y in [-1, 1]:
            var hits = index.query(Point(Float32(x), Float32(y)))
            check(len(hits) == 1 and hits[0] == 7, "sub-cell move preserves each membership exactly once")
    index.update(7, Rect(1, 1, 127, 10))
    check(len(index.query(Point(-1, -1))) == 0 and len(index.query(Point(128, 1))) == 1, "move drops old cells and includes exact far boundary")
    index.update(7, Rect(1, 1, 126, 10))
    check(len(index.query(Point(128, 1))) == 0, "resize can change only the far cell")
    index.update(7, Rect(1, 1, 40000, 10))
    index.update(7, Rect(2, 1, 40000, 10))
    check(len(index.large) == 1 and len(index.query(Point(30000, 1))) == 1, "large paths retain one overflow entry")
    index.update(7, Rect(2, 1, 10, 10))
    check(len(index.large) == 0 and len(index.query(Point(30000, 1))) == 0, "shrinking a large path retires overflow")

    # The same bucket can contain both the old and new narrow-phase targets.
    var doc = CanvasDocument()
    doc.add(CanvasObject(1, Rect(10, 10, 80, 64), "Back"))
    doc.add(CanvasObject(2, Rect(10, 10, 80, 64), "Front"))
    var cache = GeometryCache()
    var camera = Camera()
    var prior = CanvasSnapshot(doc, camera, -1, cache)
    doc.objects[1].bounds.x += 2
    var moved = CanvasSnapshot(doc, camera, -1, cache)
    check(prior.hit_object(Point(11, 20)) == 2 and moved.hit_object(Point(11, 20)) == 1, "same-cell move reveals the object behind")
    check(moved.hit_object(Point(13, 20)) == 2 and moved.hit_object(Point(91, 20)) == 2, "overlap and new extent retain front identity")

def check_localized_publication() raises:
    var canvas = rich_probe()
    var root = Rect(0, 0, 1000, 700)
    _ = canvas.localized_view(root)
    var old = canvas.snapshot()
    var owned = canvas.presentation_document()
    var detached = canvas.snapshot()
    detached.bounds[0].x = 0
    var draft = canvas.presentation_document()
    draft.objects[0].bounds.x = 0
    check(canvas.publication.bounds[0].x == 60 and canvas.document.world_bounds(1).x == 40, "returned values cannot mutate live canvas")
    var hits = canvas.geometry_cache.hits
    var builds = canvas.mounts[0].builds
    canvas.state.select(1)
    var view = canvas.localized_view(root)
    check(canvas.geometry_cache.hits == hits + 1, "selection republishes unchanged edge from cache")
    var selected = False
    for child in view.children:
        if child.id == canvas.control_id(1, ID_STRIDE - 1):
            selected = child.semantics.selected and child.bounds.x == old.bounds[0].x
    check(selected, "selection published to the projected panel")

    canvas.editor = 1
    canvas.dispatching_editor_text = True
    _ = canvas.localized_view(root)
    check(canvas.geometry_cache.hits == hits + 1, "same revision editor text reuses projection")
    canvas.dispatching_editor_text = False
    canvas.editor = -1
    canvas.state.camera.x = 2
    _ = canvas.localized_view(root)
    check(canvas.publication.bounds[0].x == 58 and canvas.mounts[0].builds == builds, "idle pan projects without measuring")
    check(old.hit_object(Point(349, 150)) == 1 and canvas.publication.hit_object(Point(349, 150)) == -1, "same-cell hit changes independently")

    # Neither a revision match nor unchanged selection certifies the geometry.
    var nodes = canvas.last_child_nodes
    canvas.document.objects[0].bounds.width += 20
    canvas.document.objects[0].bounds.x += 160
    _ = canvas.localized_view(root)
    check(canvas.publication.bounds[0].x == 218 and canvas.publication.bounds[0].width == 310, "idle publication reads current dimensions")
    check(canvas.mounts[0].builds == builds + 1 and canvas.last_child_nodes == nodes + len(canvas.mounts[0].nodes), "resize refreshes one child")
    canvas.document.remove_port(11)
    canvas.dispatching_editor_text = True
    _ = canvas.localized_view(root)
    check(len(canvas.geometry_cache.edges) == 0 and len(canvas.publication.edges) == 0 and 11 not in canvas.publication.ports, "revision change bypasses text shortcut and prunes deleted edge")
    check(old.revision == owned.revision and old.bounds[0].x == 60 and old.bounds[0].width == 290, "saved idle bounds stay exact")
    check(old.hit_object(Point(61, 150)) == 1 and old.hit_port(Point(350, 245)) == 11 and old.hit_edge(Point(410, 245)) == 1, "saved indexes retain object, port and edge hits")
    check(owned.world_bounds(1).x == 40 and 11 in owned.port_index and len(owned.edges) == 1, "saved presentation owns prior document")

    canvas.dispatching_editor_text = False
    canvas.state.begin(canvas.document, SessionKind.MOVE, Point(250, 150), 7)
    _ = canvas.state.motion(canvas.document, Point(420, 150), 7)
    _ = canvas.localized_view(root)
    var drag = canvas.snapshot()
    check(drag.bounds[0].x == 388 and canvas.document.world_bounds(1).x == 200, "drag publishes an independent preview")
    _ = canvas.command(CanvasCommand.CANCEL)
    _ = canvas.localized_view(root)
    check(canvas.publication.bounds[0].x == 218 and drag.bounds[0].x == 388 and canvas.state.history.cursor == 0, "cancel restores idle geometry without changing prior preview")

def main() raises:
    check_localized_publication()
    check_cell_updates()
    check_edge_hits()
    var source = Scene()
    source.push_clip(1, Rect(10, 20, 100, 100))
    source.append_rect(1, Rect(-100, -100, 400, 400), Color(1, 1, 1, 1))
    source.append_line(2, Point(-100, 70), Point(200, 70), Color(1, 1, 1, 1), 2)
    source.pop_clip()
    var clipped = clip_scene(source, Rect(0, 0, 500, 500))
    check(clipped.count() == 2 and clipped.command(0).bounds.x == 10 and clipped.command(0).bounds.width == 100, "native rectangle clip")
    check(abs(clipped.command(1).point_start.x - 11) < 0.001 and abs(clipped.command(1).point_end.x - 109) < 0.001, "native line stroke clip")
    var doc = CanvasDocument()
    doc.add(CanvasObject(1, Rect(-500, 80, 120, 180), "Left"))
    doc.add(CanvasObject(2, Rect(1500, 80, 120, 180), "Right"))
    doc.add_port(Port(11, 1, PortDirection.OUTPUT, 1, 0.5))
    doc.add_port(Port(20, 2, PortDirection.INPUT, 0, 0.5))
    check(doc.connect(GraphEdge(1, 11, 20, "crossing", PathKind.STRAIGHT), ConnectionPolicy()) == "", "valid edge")
    var camera = Camera(Rect(0, 0, 1000, 700))
    var cache = GeometryCache()
    var snapshot = CanvasSnapshot(doc, camera, -1, cache)
    check(len(snapshot.visible) == 0 and len(snapshot.edges) == 1, "offscreen endpoints keep crossing edge")
    check(snapshot.hit_edge(Point(500, 176)) == 1, "screen edge tolerance")
    check(snapshot.hit_edge(Point(500, 178)) == -1, "outside screen edge tolerance")
    var writes = cache.object_hits.writes
    var routes = cache.routes
    snapshot = CanvasSnapshot(doc, camera, -1, cache)
    check(cache.object_hits.writes == writes and cache.routes == routes, "unchanged publication has zero index writes/reroutes")
    for zoom in List[Float64]([0.1, 1.0, 4.0]):
        camera.zoom_at(zoom, Point(0, 0))
        snapshot = CanvasSnapshot(doc, camera, -1, cache)
        var port = camera.point(doc.anchor(11))
        check(snapshot.hit_port(Point(port.x + 10, port.y)) == 11, "screen port radius at zoom extremes")
        check(snapshot.hit_port(Point(port.x + 15, port.y), 11) == 11, "port hysteresis retention")
        check(snapshot.hit_port(Point(port.x + 17, port.y), 11) == -1, "port hysteresis release")
    var state = CanvasState(Camera(Rect(0, 0, 1000, 700)))
    state.select(1)
    state.begin(doc, SessionKind.MOVE, Point(500, 200), 7)
    _ = state.motion(doc, Point(995, 200), 7)
    var before = state.preview(doc).world_bounds(1)
    var projected_before = state.camera.rect(before)
    check(state.autopan(doc, 1), "edge autopan active")
    var after = state.preview(doc).world_bounds(1)
    var projected_after = state.camera.rect(after)
    check(abs(projected_after.x - projected_before.x) < 0.01, "autopan preserves grabbed screen point")
    check(abs(state.camera.x) <= 12.01, "autopan timestep bounded")
    state.cancel()
    check(not state.autopan(doc, 1), "cancel stops autopan")
    state.begin(doc, SessionKind.MOVE, Point(500, 200), 7)
    _ = state.motion(doc, Point(550, 220), 8)
    check(not state.active, "foreign pointer cannot manipulate")
    doc.remove_port(11)
    var committed = state.commit(doc)
    check(not committed and state.history.cursor == 0, "port deletion invalidates in-flight session")
    cache.prune(doc)
    snapshot = CanvasSnapshot(doc, camera, -1, cache)
    check(len(snapshot.edges) == 0 and len(cache.edges) == 0, "deleted paths and cache removed")
    var canvas = freeform_graph()
    canvas.state.select(1)
    _ = canvas.command(CanvasCommand.MOVE)
    var unchanged = canvas.document
    var unchanged_revision = canvas.document.revision
    check(not canvas.propose_destination(unchanged, "No-op", unchanged_revision), "semantic no-op rejected")
    _ = canvas.command(CanvasCommand.COMMIT)
    check(canvas.state.history.cursor == 0, "semantic no-op adds no history")
    _ = canvas.command(CanvasCommand.MOVE)
    var proposal = canvas.document
    var object = proposal.objects[0]
    object.bounds.x += 42
    proposal.objects[0] = object
    var revision = canvas.document.revision
    check(canvas.propose_destination(proposal, "Consumer semantic destination", revision), "application destination accepted")
    _ = canvas.localized_view(Rect(0, 0, 1000, 700))
    var destination = canvas.presentation_document()
    check(canvas.publication.bounds[0].x == canvas.state.camera.rect(destination.world_bounds(1)).x, "published semantic destination")
    destination.objects[0].bounds.x = 0
    check(canvas.presentation_document().world_bounds(1).x == proposal.world_bounds(1).x, "semantic destination uses published geometry")
    _ = canvas.command(CanvasCommand.CANCEL)
    check(canvas.document.world_bounds(1).x != proposal.world_bounds(1).x and canvas.state.history.cursor == 0, "semantic cancel no history")
    _ = canvas.command(CanvasCommand.MOVE)
    check(canvas.propose_destination(proposal, "Consumer semantic destination", revision), "semantic re-offer")
    _ = canvas.command(CanvasCommand.COMMIT)
    check(canvas.document.world_bounds(1).x == proposal.world_bounds(1).x and canvas.state.history.cursor == 1, "semantic commit one transaction")
    _ = canvas.command(CanvasCommand.UNDO)
    check(canvas.document.world_bounds(1).x != proposal.world_bounds(1).x, "semantic undo")
    print("geometry contract PASS: offscreen crossings, zoom hit tolerance, hysteresis, incremental cache/index, bounded autopan, pointer ownership, stale deletion, semantic destinations")
