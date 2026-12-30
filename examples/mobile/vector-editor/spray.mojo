"""A measured trail of resolved stamps with stable, adjustable scatter."""
from std.math import atan2
from moxi_vector.guide import PathMeasure, GUIDE_POINTS
from moxi_vector.studio import Studio
from stamps import Stamp
from along import MAX_COPIES, MAX_MARKS, MAX_GEOMETRY


def jitter(index: Int, seed: UInt32) -> Float64:
    # The same dab keeps its side when the trail grows or a slider changes.
    var v = UInt32(index)+seed
    v = (v ^ (v >> 16))*UInt32(0x7feb352d)
    v = (v ^ (v >> 15))*UInt32(0x846ca68b)
    v ^= v >> 16
    return Float64(v)/2147483647.5-1


struct Spray(Movable):
    var guide: PathMeasure
    var previous: PathMeasure
    var forces: List[Float32]
    var backup: List[Float32]
    var pressure: Bool
    var spin: Int
    var shrink: Int
    var spacing: Int
    var scatter: Int
    var follow: Bool
    var seed: UInt32
    var owner: Int
    var stylus: Bool
    var active: Bool
    var failed: Bool
    var dirty: Bool

    def __init__(out self):
        self.guide = PathMeasure()
        self.previous = PathMeasure()
        self.forces = List[Float32]()
        self.backup = List[Float32]()
        self.pressure = False
        self.spin = 0
        self.shrink = 0
        self.spacing = 100
        self.scatter = 0
        self.follow = False
        self.seed = 1
        self.owner = 0
        self.stylus = False
        self.active = False
        self.failed = False
        self.dirty = False

    def clear(mut self):
        self.guide = PathMeasure()
        self.forces = List[Float32]()
        self.failed = False
        self.dirty = True

    def use_path(mut self, book: Studio, slot: Int) raises:
        """Stage the whole guide before replacing a previous trail."""
        if self.active or not book.can_touch(slot):
            raise Error("Select an editable stroke or shape")
        ref mark = book.marks[slot]
        var delta = book.offset(slot)
        var guide = PathMeasure()
        var forces = List[Float32]()
        if mark.curve >= 0:
            ref path = book.curves[Int(mark.curve)]
            if path.compound():
                raise Error("Select a single contour")
            guide = PathMeasure(path,delta.x,delta.y)
            if mark.filled:
                guide.close()
            forces = List[Float32](capacity=len(guide._samples))
            for _ in range(len(guide._samples)):
                forces.append(1)
        else:
            if not 2 <= len(mark.points) <= GUIDE_POINTS:
                raise Error("Use a shorter stroke with length")
            var peak = Float64(0)
            for p in mark.points:
                peak = max(peak,p.width)
            for p in mark.points:
                guide.push(p.x+delta.x,p.y+delta.y)
                # Map the widest sample to full size, retaining the same
                # quarter-size floor as a pressure-sensitive swipe.
                var force = Float32(max(Float64(0),(4*p.width/peak-1)/3)) if peak > 0 else Float32(1)
                if len(forces) < len(guide._samples):
                    forces.append(force)
                else:
                    forces[len(forces)-1] = max(forces[len(forces)-1],force)
            if mark.filled:
                guide.close()
                forces = List[Float32](length=len(guide._samples),fill=1)
        if not guide.length > 0:
            raise Error("Select a longer stroke")
        self.guide = guide^
        self.forces = forces^
        self.failed = False
        self.dirty = True

    def point(mut self, x: Float64, y: Float64, id: Int, stylus: Bool, begin: Bool, end: Bool,
              cancel: Bool, force: Float32 = 1, measured: Bool = False):
        if begin:
            if cancel or (self.active and (self.stylus or not stylus)):
                return
            if not self.active:
                swap(self.previous,self.guide)
                swap(self.backup,self.forces)
            self.clear()
            self.owner = id
            self.stylus = stylus
            self.active = True
        if not self.active or id != self.owner or stylus != self.stylus:
            return
        self.dirty = True
        if not cancel and not self.failed:
            try:
                self.guide.push(x,y)
                var n = len(self.forces)
                var value = Float32(1)
                if end and n:
                    # A lift usually reports zero after contact has already ended.
                    value = self.forces[n-1]
                elif stylus and measured and force >= 0:
                    value = min(force,Float32(1))
                if len(self.guide._samples) > n:
                    self.forces.append(value)
                elif not end:
                    self.forces[n-1] = value
            except:
                self.failed = True
        if cancel or end:
            if cancel:
                swap(self.previous,self.guide)
                swap(self.backup,self.forces)
            elif self.failed:
                self.guide = PathMeasure()
                self.forces = List[Float32]()
            self.previous = PathMeasure()
            self.backup = List[Float32]()
            self.active = False
            if cancel:
                self.failed = False

    def pressure_at(self, d: Float64) -> Float64:
        if not self.pressure or not len(self.forces):
            return 1
        if len(self.forces) == 1:
            return Float64(self.forces[0])
        var lo = self.guide._segment(d)
        var a = self.guide._samples[lo].distance
        var b = self.guide._samples[lo+1].distance
        var t = (d-a)/(b-a)
        return (1-t)*Float64(self.forces[lo])+t*Float64(self.forces[lo+1])

    def stage(self, stamp: Stamp, scale: Float64, angle: Float64) raises -> Studio:
        if (self.failed or not len(self.guide._samples) or not 25 <= self.spacing <= 300
                or not 0 <= self.shrink <= 75 or not 0 <= self.spin <= 180
                or (self.pressure and len(self.forces) != len(self.guide._samples))
                or not 0 <= self.scatter <= 200 or not (scale >= 0.25 and scale <= 2) or not stamp.span > 0):
            raise Error("Invalid spray")
        var size = stamp.span*scale
        var step = size*Float64(self.spacing)/100
        var limit = min(MAX_COPIES,min(MAX_MARKS//len(stamp.slots),MAX_GEOMETRY//stamp.cost))
        var count = 1
        # Bounds include a small outward culling guard. A trail ending at
        # an exact multiple of the visible span should keep its last dab.
        if self.guide.closed:
            # Use one evenly spaced cycle with no second dab at the seam.
            var ratio = self.guide.length/step+0.5
            if ratio >= Float64(limit+1):
                raise Error("Increase spacing")
            count = max(1,Int(ratio))
            step = self.guide.length/Float64(count)
        else:
            while Float64(count)*step <= self.guide.length+step*1e-9:
                if count >= limit:
                    raise Error("Increase spacing")
                count += 1
        var batch = Studio()
        for i in range(count):
            var d = min(Float64(i)*step,self.guide.length)
            var p = self.guide.at(d)
            var t = self.guide.heading(d,step/4)
            var across = size*(Float64(self.scatter)/100)*jitter(i,self.seed) if self.guide.length > 0 else Float64(0)
            var turn = angle+Float64(self.spin)*jitter(i,self.seed+UInt32(0x31415926))
            var down = (1+jitter(i,self.seed+UInt32(0xc41a307d)))*Float64(self.shrink)/200
            var factor = max(Float64(0.25),(0.25+0.75*self.pressure_at(d))*(1-down))
            if self.follow:
                turn += atan2(t.y,t.x)*(180/3.141592653589793)
            var part = stamp.place(p.x-t.y*across,p.y+t.x*across,scale*factor,turn)
            if count*stamp.cost+batch.curve_samples_used+part.curve_samples_used > MAX_GEOMETRY:
                raise Error("Too much detail")
            batch.append_group(part^,0)
        return batch^
