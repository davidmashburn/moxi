"""Shared geometry and ordered selection for the native sketchpad example."""


from std.collections import Set
from std.memory import ArcPointer
from moxi.constraint_layout import ConstraintRegion, LinearConstraint, coordinate
from moxi.geometry import Size

comptime FREE_TARGET_STRENGTH = Float64(1)

@fieldwise_init
struct Point(Equatable, ImplicitlyCopyable):
    var x: Float32
    var y: Float32


@fieldwise_init
struct VertexKind(Equatable, ImplicitlyCopyable):
    var value: Int
    comptime FREE = Self(0)
    comptime MIDPOINT = Self(1)


@fieldwise_init
struct Vertex(ImplicitlyCopyable):
    var key: Int
    var point: Point
    var target: Point
    var kind: VertexKind
    var source_a: Int
    var source_b: Int
    var label: String


@fieldwise_init
struct Edge(Equatable, ImplicitlyCopyable):
    var a: Int
    var b: Int


@fieldwise_init
struct HitKind(Equatable, ImplicitlyCopyable):
    var value: Int
    comptime NONE = Self(0)
    comptime POINT = Self(1)
    comptime EDGE = Self(2)


@fieldwise_init
struct Hit(Equatable, ImplicitlyCopyable):
    var kind: HitKind
    var index: Int


def _distance_squared(a: Point, b: Point) -> Float32:
    var dx = a.x - b.x
    var dy = a.y - b.y
    return dx * dx + dy * dy


def _segment_distance_squared(point: Point, a: Point, b: Point) -> Float32:
    var dx = b.x - a.x
    var dy = b.y - a.y
    var length_squared = dx * dx + dy * dy
    if length_squared == 0:
        return _distance_squared(point, a)
    var t = max(
        Float32(0), min(Float32(1), ((point.x - a.x) * dx + (point.y - a.y) * dy) / length_squared)
    )
    return _distance_squared(point, Point(a.x + t * dx, a.y + t * dy))


def _letter(index: Int) -> String:
    # Continue A..Z as AA, AB, ... when a larger drawing needs labels.
    var result = ""
    var remaining = index
    while remaining >= 0:
        result = chr(65 + remaining % 26) + result
        remaining = remaining // 26 - 1
    return result


struct Geometry(ImplicitlyCopyable):
    var vertices: List[Vertex]
    var edges: List[Edge]
    var selection: List[Hit]
    var model_identity: ArcPointer[Int]

    def __init__(out self):
        self.vertices = List[Vertex]()
        self.edges = List[Edge]()
        self.selection = List[Hit]()
        self.model_identity = ArcPointer(0)

    def __init__(out self, *, copy: Self):
        self.vertices = copy.vertices.copy()
        self.edges = copy.edges.copy()
        self.selection = copy.selection.copy()
        # A copy may contain positions from an older parent allocation. Its
        # first publication must not reuse the original's host cache entry.
        self.model_identity = ArcPointer(0)

    def point(self, index: Int) -> Point:
        return self.vertices[index].point

    def add_point(mut self, x: Float32, y: Float32) -> Int:
        var index = len(self.vertices)
        self.vertices.append(Vertex(index + 1, Point(x, y), Point(x, y), VertexKind.FREE, -1, -1, ""))
        self.model_identity = ArcPointer(0)
        return index

    def solve(mut self, mut region: ConstraintRegion, size: Size) raises:
        # Keys are assigned once, independently of labels and selection order.
        # The region's required allocation bounds every solved point. Free
        # targets are weak so resize can clamp them without losing user intent.
        var keys = List[Int]()
        var constraints = List[LinearConstraint]()
        for vertex in self.vertices:
            keys.append(vertex.key)
            for axis in range(2, 4):
                constraints.append(LinearConstraint([coordinate(vertex.key, axis)], [Float64(1)]))
            if vertex.kind == VertexKind.FREE:
                constraints.append(LinearConstraint(
                    [coordinate(vertex.key, 0)], [Float64(1)], -Float64(vertex.target.x),
                    strength=FREE_TARGET_STRENGTH,
                ))
                constraints.append(LinearConstraint(
                    [coordinate(vertex.key, 1)], [Float64(1)], -Float64(vertex.target.y),
                    strength=FREE_TARGET_STRENGTH,
                ))
            else:
                var a = self.vertices[vertex.source_a].key
                var b = self.vertices[vertex.source_b].key
                for axis in range(2):
                    constraints.append(LinearConstraint(
                        [coordinate(vertex.key, axis), coordinate(a, axis), coordinate(b, axis)],
                        [Float64(1), -0.5, -0.5],
                    ))
        region.model(keys, constraints)
        var plan = region.stage(size)
        region.commit(plan)
        for i in range(len(self.vertices)):
            var rectangle = region.bounds(self.vertices[i].key)
            self.vertices[i].point = Point(rectangle.x, rectangle.y)

    def add_edge(mut self, a: Int, b: Int) -> Int:
        if a < 0 or b < 0 or a >= len(self.vertices) or b >= len(self.vertices) or a == b:
            return -1
        for i in range(len(self.edges)):
            var edge = self.edges[i]
            if (edge.a == a and edge.b == b) or (edge.a == b and edge.b == a):
                return i
        var index = len(self.edges)
        self.edges.append(Edge(a, b))
        return index

    def _valid(self, hit: Hit) -> Bool:
        if hit.kind == HitKind.POINT:
            return 0 <= hit.index < len(self.vertices)
        if hit.kind == HitKind.EDGE:
            return 0 <= hit.index < len(self.edges)
        return False

    def hit_test(
        self, x: Float32, y: Float32, point_radius: Float32 = 12, edge_radius: Float32 = 7
    ) -> Hit:
        var pointer = Point(x, y)
        var result = Hit(HitKind.NONE, -1)
        var nearest = point_radius * point_radius
        for i in range(len(self.vertices)):
            var distance = _distance_squared(pointer, self.point(i))
            # A free corner can land exactly on a dependent midpoint. Keep
            # the corner draggable without overriding a closer midpoint.
            if (
                result.kind == HitKind.POINT
                and self.vertices[i].kind == VertexKind.MIDPOINT
                and self.vertices[result.index].kind == VertexKind.FREE
                and self.point(i) == self.point(result.index)
            ):
                continue
            if distance <= nearest:
                result = Hit(HitKind.POINT, i)
                nearest = distance
        if result.kind != HitKind.NONE:
            return result
        nearest = edge_radius * edge_radius
        for i in range(len(self.edges)):
            var edge = self.edges[i]
            var distance = _segment_distance_squared(
                pointer, self.point(edge.a), self.point(edge.b)
            )
            if distance <= nearest:
                result = Hit(HitKind.EDGE, i)
                nearest = distance
        return result

    def is_selected(self, hit: Hit) -> Bool:
        for selected in self.selection:
            if selected == hit:
                return True
        return False

    def clear_selection(mut self):
        self.selection.clear()

    def select(mut self, hit: Hit, additive: Bool = False):
        if not additive:
            self.selection.clear()
        if not self._valid(hit):
            return
        if additive and self.is_selected(hit):
            var retained = List[Hit]()
            for selected in self.selection:
                if selected != hit:
                    retained.append(selected)
            self.selection = retained^
        else:
            self.selection.append(hit)

    def selected_points(self) -> List[Int]:
        var result = List[Int]()
        for selected in self.selection:
            if selected.kind == HitKind.POINT:
                result.append(selected.index)
        return result^

    def selected_edges(self) -> List[Int]:
        var result = List[Int]()
        for selected in self.selection:
            if selected.kind == HitKind.EDGE:
                result.append(selected.index)
        return result^

    def can_midpoint(self) -> Bool:
        return len(self.selection) > 0 and len(self.selected_points()) == 0

    def can_polygon(self) -> Bool:
        return len(self.selection) >= 2 and len(self.selected_edges()) == 0

    def can_label(self) -> Bool:
        return len(self.selection) > 0 and len(self.selected_edges()) == 0

    def _midpoint(mut self, edge: Edge) -> Int:
        for i in range(len(self.vertices)):
            var vertex = self.vertices[i]
            if vertex.kind != VertexKind.MIDPOINT:
                continue
            if (vertex.source_a == edge.a and vertex.source_b == edge.b) or (
                vertex.source_a == edge.b and vertex.source_b == edge.a
            ):
                return i
        var index = len(self.vertices)
        self.vertices.append(
            Vertex(index + 1, Point(0, 0), Point(0, 0), VertexKind.MIDPOINT, edge.a, edge.b, "")
        )
        self.model_identity = ArcPointer(0)
        return index

    def midpoint(mut self) -> Bool:
        if not self.can_midpoint():
            return False
        var selected_edges = self.selected_edges()
        var result = List[Hit]()
        for index in selected_edges:
            var edge = self.edges[index]
            result.append(Hit(HitKind.POINT, self._midpoint(edge)))
        self.selection = result^
        return True

    def polygon(mut self) -> Bool:
        if not self.can_polygon():
            return False
        var points = self.selected_points()
        var result = List[Hit]()
        for i in range(len(points) - 1):
            result.append(Hit(HitKind.EDGE, self.add_edge(points[i], points[i + 1])))
        if len(points) > 2:
            result.append(Hit(HitKind.EDGE, self.add_edge(points[len(points) - 1], points[0])))
        self.selection = result^
        return True

    def _next_label(self) -> String:
        for i in range(len(self.vertices) + 1):
            var label = _letter(i)
            var used = False
            for vertex in self.vertices:
                if vertex.label == label:
                    used = True
                    break
            if not used:
                return label
        return ""

    def show_selected_labels(mut self):
        if not self.can_label():
            return
        var points = self.selected_points()
        for index in points:
            if self.vertices[index].label == "":
                self.vertices[index].label = self._next_label()

    def point_label(self, index: Int) -> String:
        return self.vertices[index].label

    def positions(self) -> List[Point]:
        var result = List[Point]()
        for i in range(len(self.vertices)):
            result.append(self.point(i))
        return result^

    def translate_selection(
        mut self, dx: Float32, dy: Float32, *, rebase: Bool = False, origins: List[Point] = []
    ) -> Bool:
        # A vertex shared by several selected edges moves exactly once.
        var free = Set[Int]()
        for item in self.selection:
            if item.kind == HitKind.POINT:
                if self.vertices[item.index].kind == VertexKind.FREE:
                    free.add(item.index)
            else:
                var edge = self.edges[item.index]
                if (
                    self.vertices[edge.a].kind == VertexKind.FREE
                    and self.vertices[edge.b].kind == VertexKind.FREE
                ):
                    free.add(edge.a)
                    free.add(edge.b)
        var changed = False
        for index in free:
            var previous = self.vertices[index].target
            if rebase:
                self.vertices[index].target = (
                    origins[index] if index < len(origins) else self.vertices[index].point
                )
            self.vertices[index].target.x += dx
            self.vertices[index].target.y += dy
            changed = changed or self.vertices[index].target != previous
        if len(free) == 0:
            return False
        if changed:
            self.model_identity = ArcPointer(0)
        return True
