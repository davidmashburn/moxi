"""Resolve a saved stamp into independent, bent vector paths."""
from moxi_vector.bezier import bezier_geometry_bounds
from moxi_vector.ribbon import Ribbon, Ends, TileFit, Tiles
from moxi_vector.studio import Studio, Mark, MAX_PATH_KNOTS
from moxi_vector.visibility import InkBounds
from stamps import Stamp
from spray import Spray
from along import MAX_GEOMETRY, MAX_MARKS, MAX_COPIES
import replica


def art_bounds(stamp: Stamp) raises -> InkBounds:
    # Capture bakes in every source placement. Width padding would shorten
    # a line brush at both ends when the artist picks a thick stroke.
    var bounds = InkBounds.empty()
    for slot in stamp.slots:
        ref mark = stamp.source.marks[slot]
        if mark.curve >= 0:
            if stamp.source.path_paint(slot).ramp.end:
                raise Error("Use solid colors for Art brush")
            bounds = bounds.union(bezier_geometry_bounds(stamp.source.curves[Int(mark.curve)]))
        else:
            for p in mark.points:
                bounds = bounds.union(InkBounds(p.x,p.y,p.x,p.y))
    if not bounds.valid() or bounds.x1-bounds.x0 <= 1e-6:
        raise Error("Save a wider stamp")
    return bounds


def stage(stamp: Stamp, trail: Spray, size: Float64, zoom: Float64,
          reverse: Bool, flip: Bool, ends: Ends = Ends(0,0),
          fit: TileFit = TileFit.SINGLE, count: Int = 0) raises -> Studio:
    if trail.failed or (trail.pressure and len(trail.forces) != len(trail.guide._samples)):
        raise Error("Invalid brush trail")
    var bounds = art_bounds(stamp)
    var width = bounds.x1-bounds.x0
    var tiles = Tiles(fit,count,trail.guide.length,width*size,min(MAX_COPIES,MAX_MARKS//len(stamp.slots)),trail.guide.closed)
    if not ends.fits(width,trail.guide.length*tiles.span,size):
        raise Error("Draw longer or shorten ends")
    var ribbon = Ribbon(trail.guide,bounds,size,zoom,reverse,flip,
                        trail.forces.copy() if trail.pressure else List[Float32](),ends)
    var batch = Studio()
    var points = 0
    for tile in range(tiles.count):
        ribbon.tile(tiles,tile)
        for slot in stamp.slots:
            var room = MAX_GEOMETRY-points-batch.curve_knots_used-batch.curve_samples_used
            ref source = stamp.source.marks[slot]
            if source.curve >= 0:
                var paint = stamp.source.path_paint(slot)
                ref original = stamp.source.curves[Int(source.curve)]
                if ribbon.varying and not paint.filled:
                    var stroke = ribbon.pen_stroke(original,paint.width,room)
                    points += len(stroke)
                    var mark = Mark(stroke^,paint.color)
                    replica.validate(mark)
                    batch.append_mark(mark^)
                else:
                    var path = ribbon.path(original,min(room,MAX_PATH_KNOTS))
                    var factor = size if paint.filled else ribbon.frames[0].size
                    batch.append_curve(path^,paint.color,factor*paint.width,0,False,paint.filled,paint.outline)
            else:
                var stroke = ribbon.stroke(source.points,source.filled,room)
                points += len(stroke)
                var mark = Mark(stroke^,source.color,0,source.filled)
                replica.validate(mark)
                batch.append_mark(mark^)
            if points+batch.curve_knots_used+batch.curve_samples_used > MAX_GEOMETRY:
                raise Error("Simplify the stamp")
    return batch^
