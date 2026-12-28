"""Opt-in snapping for precision tools. A missed deadline leaves input untouched."""
from std.time import perf_counter_ns
from moxi import app_host as h
from moxi_vector.ink import InkSample
from moxi_vector.studio import Studio
from moxi_vector.snap import SnapCursor
from nodes import Nodes, ANCHOR

comptime SNAP_INPUT_NS = 750_000
comptime SNAP_RADIUS = 10


struct Guides(Movable):
    var enabled: Bool
    var showing: Bool
    var x: Float64
    var y: Float64
    var dx: Float64
    var dy: Float64

    def __init__(out self):
        self.enabled = False
        self.showing = False
        self.x = 0
        self.y = 0
        self.dx = 0
        self.dy = 0

    def target(mut self, studio: Studio, var point: InkSample, scale: Float64,
               exclude: Int = -1) -> InkSample:
        self.showing = False
        self.dx = 0
        self.dy = 0
        if not self.enabled:
            return point
        var start = perf_counter_ns()
        try:
            var cursor = SnapCursor(studio, point.x, point.y, scale, SNAP_RADIUS,
                                    include_locked=True, exclude_slot=exclude)
            for _ in range(512):
                if cursor.advance(studio, 512):
                    var hit = cursor.result()
                    if hit.complete and hit.found:
                        self.showing = True
                        self.x = hit.x
                        self.y = hit.y
                        self.dx = hit.x-point.x
                        self.dy = hit.y-point.y
                        point.x = hit.x
                        point.y = hit.y
                    break
                if perf_counter_ns()-start >= SNAP_INPUT_NS:
                    break
        except:
            return point
        return point

    def adjusted(self, var point: InkSample) -> InkSample:
        # Move the entire tangent gesture, so a snapped tap stays a corner.
        point.x += self.dx
        point.y += self.dy
        return point

    def drag(mut self, studio: Studio, node: Nodes, point: InkSample) -> InkSample:
        self.showing = False
        if not self.enabled or node.slot < 0 or node.resizing or node.grip != ANCHOR:
            return point
        var dx = point.x-node.origin.x
        var dy = point.y-node.origin.y
        if (dx*dx+dy*dy)*node.scale*node.scale < 4:
            return point
        var offset = studio.offset(node.slot)
        var curve = studio.marks[node.slot].curve >= 0
        var x = (node.knot.x if curve else node.initial.x)+offset.x+dx
        var y = (node.knot.y if curve else node.initial.y)+offset.y+dy
        _ = self.target(studio, InkSample(point.id, x, y), node.scale, node.slot)
        return self.adjusted(point)

    def overlay(self, left: Float32, top: Float32, scale: Float32):
        if not self.showing:
            return
        var x = left + Float32(self.x)*scale
        var y = top + Float32(self.y)*scale
        h.stroke_ellipse(x-12, y-12, 24, 24, 5, 0xFFFFFFFF)
        h.stroke_ellipse(x-12, y-12, 24, 24, 2, 0xA22AA2FF)
        h.line(x-18, y, x+18, y, 1, 0xA22AA2FF)
        h.line(x, y-18, x, y+18, 1, 0xA22AA2FF)
