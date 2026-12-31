"""Pick a projective surface in page coordinates and track its source."""
from std.utils import StaticTuple
from moxi import app_host as h
from moxi.pixel_lasso import PixelVertex
from moxi.pixel_perspective import ClonePlane, CloneShift
from moxi_vector.studio import PixelOrigin


comptime CORNERS = 4


struct CloneGrid(ImplicitlyCopyable):
    var count: Int
    var xs: StaticTuple[Float64,CORNERS]
    var ys: StaticTuple[Float64,CORNERS]
    var surface: Optional[ClonePlane]

    def __init__(out self):
        self.count = 0
        self.xs = StaticTuple[Float64,CORNERS](0)
        self.ys = StaticTuple[Float64,CORNERS](0)
        self.surface = None

    def corner(self, i: Int) -> PixelVertex:
        return PixelVertex(self.xs[i],self.ys[i])

    def add(mut self, point: PixelVertex) raises:
        if self.surface:
            return
        self.xs[self.count] = point.x
        self.ys[self.count] = point.y
        self.count += 1
        if self.count == CORNERS:
            self.count = 0
            self.surface = ClonePlane(self.corner(0),self.corner(1),self.corner(2),self.corner(3))
            self.count = CORNERS

    def check(self, source: PixelVertex) raises:
        var dest = source
        _ = self.surface.value().shift(source,dest)

    def shift(self, source: PixelVertex, dx: Int, dy: Int, origin: PixelOrigin) raises -> CloneShift:
        # Aligned strokes keep their first destination even after lifting.
        var dest = PixelVertex(source.x-Float64(dx),source.y-Float64(dy))
        var move = self.surface.value().shift(source,dest)
        # The brush reads layer-local centers, including on moved layers.
        move.dest.x -= Float64(origin.x)
        move.dest.y -= Float64(origin.y)
        move.source.x -= Float64(origin.x)
        move.source.y -= Float64(origin.y)
        return move

    def overlay(self, x: Float32, y: Float32, scale: Float32, light: UInt32, dark: UInt32):
        for pass_index in range(2):
            var width = Float32(3 if pass_index == 0 else 1)
            var color = dark if pass_index == 0 else light
            for i in range(self.count):
                var corner = self.corner(i)
                var px = x+Float32(corner.x)*scale
                var py = y+Float32(corner.y)*scale
                if i or self.surface:
                    var prev = self.corner((i+CORNERS-1)%CORNERS)
                    h.line(x+Float32(prev.x)*scale,y+Float32(prev.y)*scale,px,py,width,color)
                h.stroke_ellipse(px-4,py-4,8,8,width,color)
