"""Scoped geometry contracts, independent of the native host and renderer."""
from std.testing import assert_equal, assert_true
from moxi import App, Event, Point as WindowPoint, Rect
from moxi.event import (
    POINTER_DOWN_KIND, POINTER_MOVE_KIND, POINTER_UP_KIND, PointerEvent, ResizeEvent,
)
from moxi.constraint_layout import ConstraintRegion
from moxi.geometry import Size
from editor import CANVAS, Sketch
from geometry import Geometry, Point, Hit, HitKind, VertexKind


def select_point(mut geometry: Geometry, index: Int, additive: Bool = True):
    geometry.select(Hit(HitKind.POINT, index), additive)


def select_edge(mut geometry: Geometry, index: Int, additive: Bool = True):
    geometry.select(Hit(HitKind.EDGE, index), additive)


def test_ordered_selection_and_compatibility() raises:
    var geometry = Geometry()
    for i in range(4):
        _ = geometry.add_point(Float32(i) * 100, 0)
    assert_true(not geometry.can_midpoint())
    assert_true(not geometry.can_polygon())
    assert_true(not geometry.can_label())
    select_point(geometry, 2)
    select_point(geometry, 0)
    select_point(geometry, 3)
    assert_equal(geometry.selected_points()[0], 2)
    assert_equal(geometry.selected_points()[1], 0)
    assert_equal(geometry.selected_points()[2], 3)
    assert_true(geometry.can_polygon())
    assert_true(geometry.can_label())
    assert_true(not geometry.can_midpoint())
    # Toggling out and back in moves the point to the end of the order.
    select_point(geometry, 0)
    assert_equal(len(geometry.selection), 2)
    select_point(geometry, 0)
    assert_equal(geometry.selected_points()[2], 0)
    var edge = geometry.add_edge(0, 1)
    select_edge(geometry, edge)
    assert_true(not geometry.can_polygon())
    assert_true(not geometry.can_label())
    assert_true(not geometry.can_midpoint())
    select_edge(geometry, edge, False)
    assert_equal(len(geometry.selection), 1)
    assert_true(geometry.can_midpoint())
    geometry.select(Hit(HitKind.POINT, -1))
    assert_equal(len(geometry.selection), 0)


def test_connections_share_indices() raises:
    var geometry = Geometry()
    _ = geometry.add_point(0, 0)
    _ = geometry.add_point(100, 0)
    _ = geometry.add_point(100, 100)
    _ = geometry.add_point(0, 100)
    var order: List[Int] = [2, 0, 3, 1]
    for index in order:
        select_point(geometry, index)
    assert_true(geometry.polygon())
    assert_equal(len(geometry.edges), 4)
    assert_true(geometry.edges[0].a == 2 and geometry.edges[0].b == 0)
    assert_true(geometry.edges[1].a == 0 and geometry.edges[1].b == 3)
    assert_true(geometry.edges[2].a == 3 and geometry.edges[2].b == 1)
    assert_true(geometry.edges[3].a == 1 and geometry.edges[3].b == 2)
    assert_equal(len(geometry.selection), 4)
    for index in range(4):
        assert_true(geometry.selection[index] == Hit(HitKind.EDGE, index))
    assert_true(geometry.can_midpoint())
    assert_true(not geometry.can_polygon())
    assert_true(not geometry.polygon())
    assert_equal(geometry.add_edge(0, 2), 0)
    assert_equal(geometry.add_edge(1, 1), -1)
    assert_equal(geometry.add_edge(-1, 2), -1)
    geometry.clear_selection()
    for index in order:
        select_point(geometry, index)
    assert_true(geometry.polygon())
    assert_equal(len(geometry.edges), 4)
    for index in range(4):
        assert_true(geometry.selection[index] == Hit(HitKind.EDGE, index))
    geometry.clear_selection()
    select_point(geometry, 0)
    select_point(geometry, 1)
    assert_true(geometry.polygon())
    assert_equal(len(geometry.edges), 5)
    assert_true(geometry.edges[4].a == 0 and geometry.edges[4].b == 1)
    assert_equal(len(geometry.selection), 1)
    assert_true(geometry.selection[0] == Hit(HitKind.EDGE, 4))
    assert_equal(len(geometry.vertices), 4)


def test_live_midpoint_dependencies() raises:
    var geometry = Geometry()
    var region = ConstraintRegion()
    _ = geometry.add_point(0, 0)
    _ = geometry.add_point(100, 0)
    _ = geometry.add_point(100, 100)
    var first = geometry.add_edge(0, 1)
    var second = geometry.add_edge(1, 2)
    select_edge(geometry, second)
    select_edge(geometry, first)
    assert_true(geometry.midpoint())
    geometry.solve(region, Size(1000, 1000))
    assert_equal(len(geometry.vertices), 5)
    assert_true(geometry.point(3) == Point(100, 50))
    assert_true(geometry.point(4) == Point(50, 0))
    assert_true(geometry.vertices[3].kind == VertexKind.MIDPOINT)
    assert_equal(geometry.selected_points()[0], 3)
    assert_equal(geometry.selected_points()[1], 4)
    assert_true(geometry.polygon())
    var nested_edge = len(geometry.edges) - 1
    select_edge(geometry, nested_edge, False)
    assert_true(geometry.midpoint())
    geometry.solve(region, Size(1000, 1000))
    assert_equal(len(geometry.vertices), 6)
    assert_true(geometry.point(5) == Point(75, 25))
    select_point(geometry, 3, False)
    assert_true(not geometry.translate_selection(200, 200))
    select_edge(geometry, nested_edge, False)
    assert_true(not geometry.translate_selection(10, 20))
    select_point(geometry, 1, False)
    assert_true(geometry.translate_selection(40, 40))
    geometry.solve(region, Size(1000, 1000))
    assert_true(geometry.point(3) == Point(120, 70))
    assert_true(geometry.point(4) == Point(70, 20))
    assert_true(geometry.point(5) == Point(95, 45))
    select_edge(geometry, first, False)
    select_point(geometry, 1)
    assert_true(geometry.translate_selection(10, 20))
    geometry.solve(region, Size(1000, 1000))
    assert_true(geometry.point(0) == Point(10, 20))
    assert_true(geometry.point(1) == Point(150, 60))
    assert_true(geometry.point(3) == Point(125, 80))
    assert_true(geometry.point(4) == Point(80, 40))
    assert_true(geometry.point(5) == Point(102.5, 60))
    select_edge(geometry, first, False)
    assert_true(geometry.midpoint())
    assert_equal(len(geometry.vertices), 6)
    assert_equal(geometry.selected_points()[0], 4)


def test_persistent_ordered_labels() raises:
    var geometry = Geometry()
    for i in range(4):
        _ = geometry.add_point(Float32(i), 0)
    var order: List[Int] = [2, 0, 3, 1]
    for index in order:
        select_point(geometry, index)
    geometry.show_selected_labels()
    assert_equal(geometry.point_label(2), "A")
    assert_equal(geometry.point_label(0), "B")
    assert_equal(geometry.point_label(3), "C")
    assert_equal(geometry.point_label(1), "D")
    geometry.clear_selection()
    assert_equal(geometry.point_label(2), "A")
    select_point(geometry, 0)
    geometry.show_selected_labels()
    geometry.show_selected_labels()
    assert_equal(geometry.point_label(0), "B")
    assert_equal(geometry.point_label(3), "C")
    _ = geometry.add_point(10, 10)
    select_point(geometry, 4, False)
    geometry.show_selected_labels()
    assert_equal(geometry.point_label(4), "E")
    select_point(geometry, 0)
    geometry.show_selected_labels()
    assert_equal(geometry.point_label(0), "B")
    assert_equal(geometry.point_label(4), "E")


def test_hit_priority_and_copy() raises:
    var geometry = Geometry()
    var region = ConstraintRegion()
    _ = geometry.add_point(0, 0)
    _ = geometry.add_point(100, 0)
    _ = geometry.add_edge(0, 1)
    assert_true(geometry.hit_test(4, 4) == Hit(HitKind.POINT, 0))
    assert_true(geometry.hit_test(50, 6) == Hit(HitKind.EDGE, 0))
    assert_true(geometry.hit_test(50, 9).kind == HitKind.NONE)
    assert_true(geometry.hit_test(120, 0).kind == HitKind.NONE)
    assert_true(geometry.hit_test(97, 0) == Hit(HitKind.POINT, 1))
    select_point(geometry, 0)
    geometry.show_selected_labels()
    var copy = geometry
    assert_true(copy.translate_selection(20, 20))
    copy.solve(region, Size(200, 200))
    assert_true(copy.point(0) == Point(20, 20))
    assert_true(geometry.point(0) == Point(0, 0))

    # A newer midpoint must not trap a free corner dropped on it. Once
    # separated, distance wins even with overlapping hit radii.
    var corner = geometry.add_point(50, 0)
    select_edge(geometry, 0, False)
    assert_true(geometry.midpoint())
    var midpoint = geometry.selection[0]
    geometry.solve(region, Size(200, 200))
    assert_true(geometry.hit_test(50, 0) == Hit(HitKind.POINT, corner))
    select_point(geometry, corner, False)
    assert_true(geometry.translate_selection(4, 0))
    geometry.solve(region, Size(200, 200))
    assert_true(geometry.hit_test(50, 0) == midpoint)
    assert_true(geometry.hit_test(54, 0) == Hit(HitKind.POINT, corner))


def test_constraint_bounds_and_drag_targets() raises:
    var geometry = Geometry()
    var region = ConstraintRegion()
    _ = geometry.add_point(40, 60)
    _ = geometry.add_point(180, 100)
    select_edge(geometry, geometry.add_edge(0, 1))
    assert_true(geometry.midpoint())
    geometry.solve(region, Size(300, 200))
    assert_true(geometry.point(2) == Point(110, 80))
    var builds = region.solver_builds
    geometry.solve(region, Size(300, 200))
    assert_equal(region.solver_builds, builds)
    geometry.show_selected_labels()
    geometry.solve(region, Size(300, 200))
    assert_equal(region.solver_builds, builds)
    for i in range(len(geometry.vertices)):
        assert_equal(geometry.vertices[i].key, i + 1)

    geometry.solve(region, Size(100, 70))
    assert_true(geometry.point(1) == Point(100, 70))
    assert_true(geometry.point(2) == Point(70, 65))
    assert_true(geometry.vertices[1].target == Point(180, 100))
    assert_true(geometry.hit_test(100, 70) == Hit(HitKind.POINT, 1))
    assert_true(geometry.hit_test(180, 100).kind == HitKind.NONE)
    geometry.solve(region, Size(300, 200))
    assert_true(geometry.point(1) == Point(180, 100))
    assert_true(geometry.point(2) == Point(110, 80))

    select_point(geometry, 1, False)
    assert_true(geometry.translate_selection(200, 0, rebase=True))
    geometry.solve(region, Size(300, 200))
    assert_true(geometry.point(1) == Point(300, 100))
    assert_true(geometry.translate_selection(-200, 0))
    geometry.solve(region, Size(300, 200))
    assert_true(geometry.point(1) == Point(180, 100))

    geometry.solve(region, Size(100, 70))
    # A new gesture starts at the visible position, without a latent dead zone.
    assert_true(geometry.translate_selection(-15, -10, rebase=True))
    geometry.solve(region, Size(100, 70))
    assert_true(geometry.point(1) == Point(85, 60))
    geometry.solve(region, Size(300, 200))
    assert_true(geometry.point(1) == Point(85, 60))


def test_solver_against_arithmetic_oracle() raises:
    var geometry = Geometry()
    var region = ConstraintRegion()
    for _ in range(3):
        _ = geometry.add_point(0, 0)
    select_edge(geometry, geometry.add_edge(0, 1))
    assert_true(geometry.midpoint())
    select_edge(geometry, geometry.add_edge(3, 2), False)
    assert_true(geometry.midpoint())
    for step in range(256):
        var size = Size(Float32(80 + step % 13), Float32(90 + step % 17))
        var expected = List[Point]()
        for i in range(3):
            var target = Point(Float32((step * (17 + i * 2)) % 223 - 50),
                               Float32((step * (13 + i * 6)) % 237 - 40))
            geometry.vertices[i].target = target
            expected.append(Point(max(Float32(0), min(size.width, target.x)),
                                  max(Float32(0), min(size.height, target.y))))
        expected.append(Point((expected[0].x + expected[1].x) / 2,
                              (expected[0].y + expected[1].y) / 2))
        expected.append(Point((expected[3].x + expected[2].x) / 2,
                              (expected[3].y + expected[2].y) / 2))
        geometry.solve(region, size)
        for i in range(5):
            assert_true(geometry.point(i) == expected[i])


def dispatch_and_solve(mut app: App[Sketch], mut region: ConstraintRegion, event: Event) raises:
    _ = app.dispatch(event)
    var bounds = app.view.bounds_for(CANVAS)
    app.component.geo.solve(region, Size(bounds.width, bounds.height))


def test_resize_before_first_motion() raises:
    # A drag must agree with one that received an extra move before resize.
    for early_move in range(2):
        var app = App[Sketch](Sketch(), Rect(0, 0, 820, 560))
        var region = ConstraintRegion()
        ref g = app.component.geo
        _ = g.add_point(80, 80)
        _ = g.add_point(620, 80)
        select_edge(g, g.add_edge(0, 1))
        assert_true(g.midpoint())
        var wide = app.view.bounds_for(CANVAS)
        g.solve(region, Size(wide.width, wide.height))
        dispatch_and_solve(app, region, Event(PointerEvent(
            POINTER_DOWN_KIND, WindowPoint(wide.x + 620, wide.y + 80)
        )))
        if early_move:
            dispatch_and_solve(app, region, Event(PointerEvent(
                POINTER_MOVE_KIND, WindowPoint(wide.x + 615, wide.y + 80)
            )))
        dispatch_and_solve(app, region, Event(ResizeEvent(Size(560, 400))))
        var narrow = app.view.bounds_for(CANVAS)
        assert_true(app.component.held and narrow.width < 510)
        assert_equal(g.point(1).x, narrow.width)
        dispatch_and_solve(app, region, Event(PointerEvent(
            POINTER_UP_KIND, WindowPoint(narrow.x + 510, narrow.y + 120)
        )))
        assert_true(not app.component.held)
        assert_equal(g.point(1).x, narrow.width)
        assert_equal(g.point(2).x, (80 + narrow.width) / 2)
        dispatch_and_solve(app, region, Event(ResizeEvent(Size(820, 560))))
        assert_true(g.point(0) == Point(80, 80))
        assert_true(g.point(1) == Point(510, 120))
        assert_true(g.point(2) == Point(295, 100))


def main() raises:
    test_ordered_selection_and_compatibility()
    test_connections_share_indices()
    test_live_midpoint_dependencies()
    test_persistent_ordered_labels()
    test_hit_priority_and_copy()
    test_constraint_bounds_and_drag_targets()
    test_solver_against_arithmetic_oracle()
    test_resize_before_first_motion()
    print("sketchpad geometry: 8 contract checks passed (256 bounded solver states)")
