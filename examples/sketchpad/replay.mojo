"""Send native events to the mounted sketch. Assertions only read application state."""
from std.ffi import external_call
from std.sys import argv
from moxi.event import POINTER_DOWN_KIND, DRAG_UPDATE_KIND, POINTER_UP_KIND, FOCUS_KIND
from std.time import perf_counter_ns
from std.testing import assert_true, assert_equal
from moxi import Point
from moxi.macos import MacOSWindow
from geometry import Hit, HitKind, Geometry, VertexKind
from editor import ARROW, SEGMENT, CANVAS, MIDPOINTS, SEGMENTS, LABELS
from host import Host

comptime DOWN = 0
comptime MOVE = 1
comptime UP = 2


def pointer(mut h: Host, mut w: MacOSWindow, phase: Int, p: Point, target: Int = CANVAS) raises:
    var b = h.app.view.bounds_for(target)
    h.drain(w)
    print("pointer", phase, "target", target, "local", p.x, p.y)
    var kind = POINTER_DOWN_KIND if phase == DOWN else (DRAG_UPDATE_KIND if phase == MOVE else POINTER_UP_KIND)
    external_call["moxi_replay_post_pointer", NoneType](Int32(kind), b.x + p.x, b.y + p.y)
    h.drain(w)


def tracking(mut h: Host, mut w: MacOSWindow, entering: Bool, p: Point) raises:
    var b = h.app.view.bounds_for(CANVAS)
    print("tracking enter", entering, p.x, p.y)
    external_call["moxi_replay_tracking", NoneType](Int32(entering), b.x + p.x, b.y + p.y)
    h.drain(w)


def click(mut h: Host, mut w: MacOSWindow, p: Point, target: Int = CANVAS) raises:
    pointer(h, w, DOWN, p, target)
    pointer(h, w, UP, p, target)


def drag(mut h: Host, mut w: MacOSWindow, a: Point, b: Point) raises:
    pointer(h, w, DOWN, a)
    pointer(h, w, MOVE, b)
    pointer(h, w, UP, b)


def capture(mut h: Host, mut w: MacOSWindow, directory: String, name: String) raises:
    h.render(w)
    var path = directory + "/" + name + ".png"
    assert_equal(external_call["moxi_replay_capture", Int32](path.as_c_string_span().ptr()), Int32(1))
    ref g = h.app.component.geo
    print(name, "held", h.app.component.held, "edges", len(g.edges), "points", len(g.vertices))
    print(" menu enabled: Midpoints", menu_enabled(MIDPOINTS),
          "Segments", menu_enabled(SEGMENTS), "Show Labels", menu_enabled(LABELS))
    for item in g.selection:
        print(" selected", "point" if item.kind == HitKind.POINT else "edge", item.index)
    for i in range(len(g.vertices)):
        var p = g.point(i)
        print(
            " point",
            i,
            p.x,
            p.y,
            "parents",
            g.vertices[i].source_a,
            g.vertices[i].source_b,
            g.point_label(i),
        )
    for i in range(len(g.edges)):
        print(" edge", i, g.edges[i].a, g.edges[i].b)


def menu_enabled(id: Int) -> Bool:
    return external_call["moxi_replay_command_enabled", Int32](Int32(id)) != 0


def choose(mut h: Host, mut w: MacOSWindow, id: Int, enabled: Bool = True) raises:
    assert_equal(menu_enabled(id), enabled)
    print("menu", id, "enabled", enabled)
    external_call["moxi_replay_choose_command", NoneType](Int32(id))
    h.drain(w)


def coords(g: Geometry, i: Int, p: Point) raises:
    var actual = g.point(i)
    assert_equal(actual.x, p.x)
    assert_equal(actual.y, p.y)


def average(a: Point, b: Point) -> Point:
    return Point((a.x + b.x) / 2, (a.y + b.y) / 2)


def vertex(g: Geometry, i: Int) -> Point:
    var p = g.point(i)
    return Point(p.x, p.y)


def invariant(
    g: Geometry, order: List[Int], points: List[Point], moved: Int = -1, at: Point = Point(0, 0)
) raises:
    # Derive the expected graph and coordinates from the fixture, even if a
    # drag accidentally moved another corner or rewired a shared endpoint.
    assert_equal(len(g.vertices), 8)
    assert_equal(len(g.edges), 8)
    for i in range(4):
        assert_true(g.vertices[i].kind == VertexKind.FREE)
        coords(g, i, at if i == moved else points[i])
        var a = order[i]
        var b = (a + 1) % 4
        assert_equal(g.edges[a].a, a)
        assert_equal(g.edges[a].b, b)
        assert_true(g.vertices[4 + i].kind == VertexKind.MIDPOINT)
        assert_equal(g.vertices[4 + i].source_a, a)
        assert_equal(g.vertices[4 + i].source_b, b)
        coords(g, 4 + i, average(at if a == moved else points[a], at if b == moved else points[b]))
        var inner = g.edges[4 + i]
        assert_equal(inner.a, 4 + i)
        assert_equal(inner.b, 4 + (i + 1) % 4)
    for i in range(2):
        var a = vertex(g, 4 + i)
        var b = vertex(g, 4 + (i + 1) % 4)
        var c = vertex(g, 4 + (i + 2) % 4)
        var d = vertex(g, 4 + (i + 3) % 4)
        assert_equal(b.x - a.x, c.x - d.x)
        assert_equal(b.y - a.y, c.y - d.y)


def replay(mut h: Host, mut w: MacOSWindow, directory: String, irregular: Bool) raises:
    h.drain(w)
    ref g = h.app.component.geo
    assert_equal(len(g.vertices), 0)
    assert_equal(len(g.edges), 0)
    assert_equal(len(g.selection), 0)
    assert_true(not menu_enabled(LABELS))
    assert_true(not menu_enabled(MIDPOINTS) and not menu_enabled(SEGMENTS))
    capture(h, w, directory, "00-blank")
    click(h, w, Point(25, 16), SEGMENT)
    assert_equal(h.app.component.tool, SEGMENT)
    var points: List[Point] = [Point(226, 330), Point(324, 384), Point(444, 315), Point(391, 100)]
    if irregular:
        points = [Point(98, 170), Point(360, 241), Point(562, 367), Point(430, 95)]
    for i in range(4):
        if i == 3:
            var near_start = Point(points[0].x + 5, points[0].y - 3)
            pointer(h, w, DOWN, points[i])
            pointer(h, w, MOVE, near_start)
            assert_equal(len(g.edges), 3)
            capture(h, w, directory, "01-closing-snap")
            pointer(h, w, UP, near_start)
        elif irregular and i == 1:
            click(h, w, points[i])
            assert_true(h.app.component.awaiting_endpoint)
            click(h, w, points[i + 1])
            assert_true(not h.app.component.awaiting_endpoint)
        else:
            drag(h, w, points[i], points[i + 1])
        assert_equal(len(g.edges), i + 1)
        assert_equal(len(g.vertices), min(i + 2, 4))
        assert_equal(g.edges[i].a, i)
        assert_equal(g.edges[i].b, (i + 1) % 4)
        if i == 1:
            capture(h, w, directory, "01-two-sides")
    click(h, w, Point(25, 16), ARROW)
    assert_equal(h.app.component.tool, ARROW)
    var moved_corner = Point(points[0].x - 20, points[0].y + 10)
    drag(h, w, points[0], moved_corner)
    coords(g, 0, moved_corner)
    drag(h, w, moved_corner, points[0])
    coords(g, 0, points[0])
    var side = average(points[0], points[1])
    var shifted = Point(side.x + 20, side.y - 9)
    drag(h, w, side, shifted)
    coords(g, 0, Point(points[0].x + 20, points[0].y - 9))
    coords(g, 1, Point(points[1].x + 20, points[1].y - 9))
    drag(h, w, shifted, side)
    coords(g, 0, points[0])
    coords(g, 1, points[1])
    click(h, w, Point(20, 20))
    assert_equal(len(g.selection), 0)
    capture(h, w, directory, "02-closed")
    click(h, w, points[0])
    assert_true(not menu_enabled(MIDPOINTS) and not menu_enabled(SEGMENTS) and menu_enabled(LABELS))
    click(h, w, points[1])
    assert_true(not menu_enabled(MIDPOINTS) and menu_enabled(SEGMENTS) and menu_enabled(LABELS))
    click(h, w, Point(20, 20))
    click(h, w, side)
    assert_true(menu_enabled(MIDPOINTS) and not menu_enabled(SEGMENTS) and not menu_enabled(LABELS))
    click(h, w, points[2])
    choose(h, w, MIDPOINTS, False)
    choose(h, w, SEGMENTS, False)
    choose(h, w, LABELS, False)
    assert_equal(len(g.vertices), 4)
    assert_equal(len(g.edges), 4)
    assert_equal(len(g.selection), 2)
    assert_true(g.selection[0] == Hit(HitKind.EDGE, 0))
    assert_true(g.selection[1] == Hit(HitKind.POINT, 2))
    capture(h, w, directory, "03-mixed")
    click(h, w, Point(points[3].x, points[3].y - 15))
    assert_equal(len(g.selection), 0)
    assert_true(not menu_enabled(MIDPOINTS) and not menu_enabled(SEGMENTS) and not menu_enabled(LABELS))
    var order: List[Int] = [3, 2, 1, 0]
    if irregular:
        order = [0, 1, 2, 3]
    for i in range(4):
        var e = order[i]
        click(h, w, average(points[e], points[(e + 1) % 4]))
        assert_equal(len(g.selection), i + 1)
        assert_true(g.selection[i] == Hit(HitKind.EDGE, e))
    var last_edge = order[3]
    var last_target = average(points[last_edge], points[(last_edge + 1) % 4])
    click(h, w, last_target)
    assert_equal(len(g.selection), 3)
    for i in range(3):
        assert_true(g.selection[i] == Hit(HitKind.EDGE, order[i]))
    click(h, w, last_target)
    assert_equal(len(g.selection), 4)
    assert_true(g.selection[3] == Hit(HitKind.EDGE, last_edge))
    capture(h, w, directory, "04-selected-sides")
    var group_offset = Point(last_target.x + 16, last_target.y + 8)
    drag(h, w, last_target, group_offset)
    for i in range(4):
        coords(g, i, Point(points[i].x + 16, points[i].y + 8))
    drag(h, w, group_offset, last_target)
    for i in range(4):
        coords(g, i, points[i])
        assert_true(g.selection[i] == Hit(HitKind.EDGE, order[i]))
    choose(h, w, MIDPOINTS)
    for i in range(4):
        assert_true(g.selection[i] == Hit(HitKind.POINT, 4 + i))
        var e = g.edges[order[i]]
        assert_equal(g.vertices[4 + i].source_a, e.a)
        assert_equal(g.vertices[4 + i].source_b, e.b)
    capture(h, w, directory, "05-midpoints")
    choose(h, w, LABELS)
    var labels: List[String] = ["A", "B", "C", "D"]
    for i in range(4):
        assert_equal(g.point_label(4 + i), labels[i])
        assert_true(g.selection[i] == Hit(HitKind.POINT, 4 + i))
    capture(h, w, directory, "06-labels")
    choose(h, w, SEGMENTS)
    assert_equal(len(g.selection), 4)
    for i in range(4):
        assert_true(g.selection[i] == Hit(HitKind.EDGE, 4 + i))
    capture(h, w, directory, "07-constructed")
    invariant(g, order, points)
    click(h, w, Point(20, 20))
    assert_equal(len(g.selection), 0)
    capture(h, w, directory, "07-inner")
    for i in range(4, 8):
        var midpoint = vertex(g, i)
        var attempt = Point(midpoint.x + 28, midpoint.y - 34)
        pointer(h, w, DOWN, midpoint)
        pointer(h, w, MOVE, attempt)
        assert_true(h.app.component.held and h.app.component.moved)
        assert_equal(len(g.selection), 1)
        assert_true(g.selection[0] == Hit(HitKind.POINT, i))
        invariant(g, order, points)
        pointer(h, w, UP, attempt)
        assert_true(not h.app.component.held)
        invariant(g, order, points)
    for i in range(3):
        var original = points[i]
        var offset = Point(original.x + 19, original.y - 24)
        drag(h, w, original, offset)
        invariant(g, order, points, i, offset)
        drag(h, w, offset, original)
        invariant(g, order, points, i, original)
    pointer(h, w, DOWN, points[3])
    var bent = Point(points[3].x - 83, points[3].y + 37)
    pointer(h, w, MOVE, bent)
    assert_true(h.app.component.held)
    invariant(g, order, points, 3, bent)
    capture(h, w, directory, "08-held")
    var concave = Point(330, 312)
    pointer(h, w, MOVE, concave)
    assert_true(h.app.component.held)
    invariant(g, order, points, 3, concave)
    capture(h, w, directory, "09-held-again")
    pointer(h, w, UP, concave)
    assert_true(not h.app.component.held)
    invariant(g, order, points, 3, concave)
    capture(h, w, directory, "10-released")
    drag(h, w, concave, points[3])
    invariant(g, order, points)
    capture(h, w, directory, "11-reversed")
    click(h, w, Point(20, 20))
    capture(h, w, directory, "12-restored")

    # A genuine cancellation must still end capture, unlike a tracking exit.
    pointer(h, w, DOWN, points[3])
    assert_true(h.app.component.held)
    external_call["moxi_replay_inject", NoneType](
        Int32(FOCUS_KIND), Float32(0), Float32(0), Int32(0), Int32(0)
    )
    h.drain(w)
    assert_true(not h.app.component.held)
    pointer(h, w, MOVE, bent)
    pointer(h, w, UP, bent)
    invariant(g, order, points)
    print("resign-key cancellation passed")

    # An independent corner dropped on a dependent midpoint must be recoverable.
    drag(h, w, points[3], side)
    invariant(g, order, points, 3, side)
    drag(h, w, side, points[3])
    invariant(g, order, points)
    print("coincident corner reversal passed")

    # Exercise the same bounded region through captured pointer input and a
    # real window resize. Keep the midpoint arithmetic independent of Kiwi.
    var canvas = h.app.view.bounds_for(CANVAS)
    var start = points[2]
    var beyond = Point(w.size().width - canvas.x + 40, start.y)
    var builds = h.layout.solver_builds
    pointer(h, w, DOWN, start)
    tracking(h, w, False, beyond)
    assert_true(h.app.component.held, "exiting with the button down must preserve capture")
    var t0 = perf_counter_ns()
    pointer(h, w, MOVE, beyond)
    var elapsed = perf_counter_ns() - t0
    assert_true(h.app.component.held)
    assert_true(h.layout.solver_builds > builds)
    invariant(g, order, points, 2, Point(canvas.width, start.y))
    print("edge drag dispatch through present (ns)", elapsed)
    capture(h, w, directory, "13-held-at-boundary")
    tracking(h, w, True, start)
    pointer(h, w, MOVE, start)
    pointer(h, w, UP, start)
    coords(g, 2, start)
    var near_edge = Point(canvas.width - 12, start.y)
    drag(h, w, start, near_edge)
    var original_size = w.size()
    external_call["moxi_replay_resize", NoneType](Float32(560), original_size.height)
    h.drain(w)
    var narrow = h.app.view.bounds_for(CANVAS)
    assert_true(narrow.width < near_edge.x)
    invariant(g, order, points, 2, Point(narrow.width, start.y))
    capture(h, w, directory, "14-narrow")
    external_call["moxi_replay_resize", NoneType](original_size.width, original_size.height)
    h.drain(w)
    invariant(g, order, points, 2, near_edge)
    builds = h.layout.solver_builds
    capture(h, w, directory, "15-restored-size")
    assert_equal(h.layout.solver_builds, builds)
    print("solver builds", builds)
    pointer(h, w, DOWN, near_edge)
    for i in range(4, 28):
        var sample = Point(near_edge.x - Float32(i), near_edge.y)
        t0 = perf_counter_ns()
        pointer(h, w, MOVE, sample)
        print("held move ns", perf_counter_ns() - t0)
        invariant(g, order, points, 2, sample)
    pointer(h, w, UP, Point(near_edge.x - 27, near_edge.y))
    var last = Point(near_edge.x - 27, near_edge.y)
    pointer(h, w, DOWN, last)
    pointer(h, w, MOVE, near_edge)
    tracking(h, w, False, beyond)
    pointer(h, w, MOVE, beyond)
    assert_true(h.app.component.held)
    beyond.y += 24
    pointer(h, w, MOVE, beyond)
    invariant(g, order, points, 2, Point(canvas.width, beyond.y))
    pointer(h, w, UP, beyond)
    assert_true(not h.app.component.held)
    coords(g, 2, Point(canvas.width, beyond.y))
    tracking(h, w, True, last)
    invariant(g, order, points, 2, Point(canvas.width, beyond.y))
    print("outside drag, re-entry and outside release passed")


def main() raises:
    var args = argv()
    var window = MacOSWindow()
    var host = Host(window)
    host.render(window)
    replay(host, window, args[1], args[2] == "irregular")
    window.close()
