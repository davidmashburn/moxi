"""Angular placement for radial copies of a motif in drawing coordinates."""
from std.math import sqrt
from .visibility import InkBounds
from .affine import Affine, WidthPolicy

comptime MIN_TOTAL = 3
comptime MAX_TOTAL = 16
comptime FULL_TURN = 360


struct RadialLayout(ImplicitlyCopyable):
    var x: Float64
    var y: Float64
    var sweep: Int
    var reverse: Bool
    var upright: Bool

    def __init__(out self, x: Float64, y: Float64, sweep: Int = FULL_TURN,
                 reverse: Bool = False, upright: Bool = False):
        self.x = x
        self.y = y
        self.sweep = sweep
        self.reverse = reverse
        self.upright = upright

    def radius(self, box: InkBounds) -> Float64:
        var dx = (box.x0+box.x1)/2-self.x
        var dy = (box.y0+box.y1)/2-self.y
        return sqrt(dx*dx+dy*dy)

    def usable(self, box: InkBounds) -> Bool:
        if (not 1 <= self.sweep <= FULL_TURN or not box.valid()
                or not abs(self.x) <= 1e12 or not abs(self.y) <= 1e12):
            return False
        return not self.upright or self.x != (box.x0+box.x1)/2 or self.y != (box.y0+box.y1)/2

    def matrix(self, index: Int, total: Int, box: InkBounds) raises -> Affine:
        if not MIN_TOTAL <= total <= MAX_TOTAL or not 1 <= index < total or not self.usable(box):
            raise Error("Invalid radial repeat")
        # Close a full circle without duplicating the source. An open
        # sweep includes the last ray, so both ends can be placed exactly.
        var steps = total if self.sweep == FULL_TURN else total-1
        var angle = Float64(self.sweep*index)/Float64(steps)
        var turn = Affine(-angle if self.reverse else angle,1,self.x,self.y,WidthPolicy.KEEP)
        if not self.upright:
            return turn
        var dx = (box.x0+box.x1)/2-self.x
        var dy = (box.y0+box.y1)/2-self.y
        var v = turn.vector(dx,dy)
        return Affine(0,1,0,0,WidthPolicy.KEEP,v.x-dx,v.y-dy)
