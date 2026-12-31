"""Incrementally trace a page selection, including sparse and feathered masks."""
from std.math import ceil
from moxi.pixel_channel import LIMIT
from moxi.pixel_lasso import MaskRow, MASK_SPAN
from moxi.pixel_marquee import PixelMarquee
from moxi.pixel_tiles import TileBounds
from .bezier import BezierPath
from .pixel_outline import PixelOutline


comptime DEFAULT_THRESHOLD = 128
# At most one uncertain row of MASK_SPAN cells per step. Prevent pathological
# inputs from keeping a mobile document busy indefinitely.
comptime _WORK_LIMIT = 1<<21


def _cut(low: Int, high: Int, edge: Float64, radius: Int) -> Int:
    # Outside the feather band coverage is constant along this axis.
    # Inside, isolate single cells. Bisect the band to bound stack depth.
    var start = edge-Float64(radius)
    var stop = edge+Float64(radius)
    if high-low <= 1 or start >= Float64(high) or stop <= Float64(low):
        return 0
    if start >= Float64(low+1):
        return Int(start)
    if stop <= Float64(high-1):
        return Int(ceil(stop))
    return low+(high-low)//2


struct SelectionTrace(Movable):
    var _region: PixelMarquee
    var _threshold: Int
    var _stack: List[TileBounds]
    var _outline: PixelOutline
    var _work: Int
    var _failed: Bool

    def __init__(out self, region: PixelMarquee, width: Int, height: Int,
                 threshold: Int = DEFAULT_THRESHOLD) raises:
        if not region.active() or not 0 < width <= LIMIT or not 0 < height <= LIMIT:
            raise Error("Choose a pixel selection on the page")
        if not 1 <= threshold <= 255:
            raise Error("Invalid selection threshold")
        self._region = region
        self._threshold = threshold
        self._stack = List[TileBounds]()
        self._stack.append(TileBounds(0,0,width,height))
        self._outline = PixelOutline()
        self._work = 0
        self._failed = False

    def _step(mut self) raises:
        var box = self._stack.pop()
        var x = box.x
        var y = box.y
        var r = box.right
        var b = box.bottom
        var w = r-x
        var h = b-y
        # Split also at translated channel bounds. Otherwise a single
        # off-grid edge on a full mask can force a million row reads.
        var radius = self._region.feather
        var constant = True
        for i in range(self._region.count()):
            var part = self._region.part(i)
            if part.ellipse or part.lasso.count():
                if part.uniform(x,y,r,b) < 0:
                    constant = False
                continue
            var dx = max(_cut(x,r,part.left,radius),_cut(x,r,part.right,radius))
            if dx:
                self._stack.append(TileBounds(dx,y,r,b))
                self._stack.append(TileBounds(x,y,dx,b))
                return
            var dy = max(_cut(y,b,part.top,radius),_cut(y,b,part.bottom,radius))
            if dy:
                self._stack.append(TileBounds(x,dy,r,b))
                self._stack.append(TileBounds(x,y,r,dy))
                return
            # Clipping of each filter window is now constant. Only
            # variations inside the channel can change the result.
            if part.channel.tiles():
                var x0 = max(x-radius,Int(part.left))
                var y0 = max(y-radius,Int(part.top))
                var x1 = min(r+radius,Int(part.right))
                var y1 = min(b+radius,Int(part.bottom))
                if (x0 < x1 and y0 < y1 and part.channel.uniform(
                        x0-Int(part.left),y0-Int(part.top),
                        x1-Int(part.left),y1-Int(part.top)) < 0):
                    constant = False
        if constant:
            if Int(self._region.coverage(x,y)) >= self._threshold:
                self._outline.add(x,y,r,b)
            return
        if h == 1 and w <= MASK_SPAN:
            var row = MaskRow(0)
            var level = self._region.row(x,y,w,row)
            if level >= 0:
                if level >= self._threshold:
                    self._outline.add(x,y,r,b)
                return
            var i = 0
            while i < w:
                if Int(row[i]) < self._threshold:
                    i += 1
                    continue
                var first = i
                i += 1
                while i < w and Int(row[i]) >= self._threshold:
                    i += 1
                self._outline.add(x+first,y,x+i,b)
            return
        var level = self._region.uniform(x,y,r,b)
        if level >= 0:
            if level >= self._threshold:
                self._outline.add(x,y,r,b)
            return
        # Depth first. Keep only the siblings of the current chain,
        # never a list of every selected tile or a page-sized bitmap.
        if w > MASK_SPAN and w >= h:
            var mid = x+w//2
            self._stack.append(TileBounds(mid,y,r,b))
            self._stack.append(TileBounds(x,y,mid,b))
        else:
            var mid = y+h//2
            self._stack.append(TileBounds(x,mid,r,b))
            self._stack.append(TileBounds(x,y,r,mid))

    def advance(mut self, steps: Int) raises -> Bool:
        if self._failed or steps < 0:
            raise Error("Invalid trace operation")
        self._failed = True
        for _ in range(steps):
            if not len(self._stack):
                break
            if self._work == _WORK_LIMIT:
                raise Error("Trace a smaller selection")
            self._step()
            self._work += 1
        self._failed = False
        return not len(self._stack)

    def finish(deinit self) raises -> BezierPath:
        if self._failed or len(self._stack):
            raise Error("Incomplete selection trace")
        return self._outline^.finish()
