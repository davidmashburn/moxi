"""Preview an expanded stamp lattice in a snapshot of one closed path."""
from moxi_vector.bezier import BezierPath, bezier_geometry_bounds
from moxi_vector.studio import Studio
from moxi_vector.visibility import InkBounds
from moxi_vector.tiles import tile_centers
from along import MAX_COPIES, MAX_MARKS, MAX_GEOMETRY
from stamps import Stamp
from transform import selection_bounds


struct PatternFill(Movable):
    var boundary: BezierPath
    var box: InkBounds
    var tile: InkBounds
    var slot: Int
    var brick: Bool
    var gap: Int

    def __init__(out self, book: Studio, slot: Int, stamp: Stamp) raises:
        self.boundary = book.inside_boundary(slot)
        self.box = bezier_geometry_bounds(self.boundary)
        self.tile = selection_bounds(stamp.source,stamp.slots)
        self.slot = slot
        self.brick = False
        self.gap = 0

    def stage(self, stamp: Stamp, x: Float64, y: Float64, scale: Float64, angle: Float64) raises -> Studio:
        var limit = min(MAX_COPIES,MAX_MARKS//len(stamp.slots),MAX_GEOMETRY//stamp.cost)
        var centers = tile_centers(self.box,x,y,(self.tile.x1-self.tile.x0)*scale,
            (self.tile.y1-self.tile.y0)*scale,angle,self.gap,self.brick,limit)
        var batch = Studio()
        for p in centers:
            var part = stamp.place(p.x,p.y,scale,angle)
            if stamp.cost*len(centers)+batch.curve_samples_used+part.curve_samples_used > MAX_GEOMETRY:
                raise Error("Too much pattern detail")
            batch.append_group(part^,0)
        return batch^
