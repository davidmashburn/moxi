"""Trace the exact pixel edges of a disjoint set of filled rectangles.

Store the mixed difference of the binary coverage grid. Each rectangle adds
four signed corners. Adjacent spans cancel even when they came from different
tiles. A straight edge costs nothing between its endpoints.
"""
from moxi.pixel_channel import LIMIT
from .bezier import BezierPath
from .studio import MAX_PATH_KNOTS


comptime _STRIDE = LIMIT+1
comptime _EAST = 0
comptime _SOUTH = 1
comptime _WEST = 2
comptime _NORTH = 3
# Allow transient seams while still rejecting noisy input early.
comptime _SCRATCH = 4*MAX_PATH_KNOTS


def _transpose(point: Int) -> Int:
    return point%_STRIDE*_STRIDE+point//_STRIDE


struct PixelOutline(Movable):
    var _corners: Dict[Int,Int]

    def __init__(out self):
        self._corners = Dict[Int,Int]()

    def _add(mut self, point: Int, delta: Int) raises:
        var total = self._corners.pop(point,0)+delta
        if total:
            if len(self._corners) >= _SCRATCH:
                raise Error("Too many selection edges to trace")
            self._corners[point] = total

    def add(mut self, x: Int, y: Int, right: Int, bottom: Int) raises:
        """Add a selected half-open box. Discard the builder on error."""
        if not (0 <= x < right <= LIMIT and 0 <= y < bottom <= LIMIT):
            raise Error("Invalid selection span")
        self._add(y*_STRIDE+x,1)
        self._add(y*_STRIDE+right,-1)
        self._add(bottom*_STRIDE+x,-1)
        self._add(bottom*_STRIDE+right,1)

    def _connect(self, order: List[Int], vertical: Bool, mut edges: Dict[Int,Int]) raises:
        # Integrating along a row gives the coverage below minus that
        # above. Along a column it gives right minus left. Direct every
        # edge with the filled cells on its right in page coordinates.
        var level = 0
        var last = 0
        for key in order:
            var point = _transpose(key) if vertical else key
            if level:
                if key//_STRIDE != last//_STRIDE:
                    raise Error("Unclosed selection edge")
                var prior = _transpose(last) if vertical else last
                if vertical:
                    if level > 0:
                        edges[point*4+_NORTH] = prior
                    else:
                        edges[prior*4+_SOUTH] = point
                elif level > 0:
                    edges[prior*4+_EAST] = point
                else:
                    edges[point*4+_WEST] = prior
            level += self._corners[point]
            if abs(level) > 1:
                raise Error("Overlapping selection spans")
            last = key
        if level:
            raise Error("Unclosed selection edge")

    def finish(deinit self) raises -> BezierPath:
        var rows = List[Int]()
        var columns = List[Int]()
        var count = 0
        for point in self._corners.keys():
            count += abs(self._corners[point])
            if count > MAX_PATH_KNOTS:
                raise Error("Selection exceeds the path node limit")
            rows.append(point)
            columns.append(_transpose(point))
        if not count:
            raise Error("No pixels meet the selection threshold")
        sort(rows)
        sort(columns)
        var edges = Dict[Int,Int]()
        self._connect(rows,False,edges)
        self._connect(columns,True,edges)
        var path = BezierPath(MAX_PATH_KNOTS)
        for point in rows:
            for direction in range(4):
                var edge = point*4+direction
                if edge not in edges:
                    continue
                var first = edge
                var start = path.count()
                while True:
                    var p = edge//4
                    path.append_line(Float64(p%_STRIDE),Float64(p//_STRIDE))
                    var endpoint = edges.pop(edge,-1)
                    if endpoint < 0:
                        raise Error("Incomplete selection outline")
                    # Two pixels touching only at a corner stay separate.
                    # Turn right where both continuations are possible.
                    var right = endpoint*4+(edge+1)%4
                    var left = endpoint*4+(edge+3)%4
                    edge = right if right == first or right in edges else left
                    if edge == first:
                        break
                if start or len(edges):
                    path.close_loop(start)
        path.set_closed(True)
        path.even_odd = True
        path.validate_loops()
        return path^
