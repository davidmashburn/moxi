"""Whole-layer resize gestures. All distances except hit radii are in page pixels."""
from std.math import floor, isfinite
from moxi.pixel_tiles import MAX_SIDE
from moxi_vector.ink import InkSample
from moxi_vector.studio import PixelOrigin


comptime _HIT = 22


def show_grip(horizontal: Int, vertical: Int, width: Float64, height: Float64) -> Bool:
    # Always keep corners. Add side grips when their touch targets fit.
    if not horizontal:
        return vertical != 0 and width >= 4*_HIT
    return vertical != 0 or height >= 4*_HIT


def _size(current: Int, change: Float64) -> Int:
    return Int(floor(max(1.0,min(Float64(MAX_SIDE),Float64(current)+change))+0.5))


struct ScaleHandles(ImplicitlyCopyable):
    var enabled: Bool
    var dragging: Bool
    var horizontal: Int
    var vertical: Int
    var trial_width: Int
    var trial_height: Int
    var _anchor: InkSample
    var _pen: Bool

    def __init__(out self):
        self.enabled = False
        self.dragging = False
        self.horizontal = 0
        self.vertical = 0
        self.trial_width = 0
        self.trial_height = 0
        self._anchor = InkSample(0,0,0)
        self._pen = False

    def _pick(mut self, point: InkSample, zoom: Float64, origin: PixelOrigin,
              width: Int, height: Int, w: Int, h: Int):
        # Match PixelTransform's whole-pixel center even on odd dimensions.
        var x = point.x-Float64(origin.x+width//2-w//2)-Float64(w)*0.5
        var y = point.y-Float64(origin.y+height//2-h//2)-Float64(h)*0.5
        # An indirect drag in the same quadrant can reach a covered grip.
        self.horizontal = -1 if x < 0 else 1
        self.vertical = -1 if y < 0 else 1
        var nearest = Float64(_HIT*_HIT)
        for i in range(-1,2):
            for j in range(-1,2):
                if not show_grip(i,j,Float64(w)*zoom,Float64(h)*zoom):
                    continue
                var dx = (x-Float64(i*w)*0.5)*zoom
                var dy = (y-Float64(j*h)*0.5)*zoom
                var distance = dx*dx+dy*dy
                if distance < nearest:
                    self.horizontal = i
                    self.vertical = j
                    nearest = distance

    def _resize(mut self, point: InkSample, width: Int, height: Int, w: Int, h: Int, linked: Bool):
        # The opposite side travels the same distance in reverse.
        var dx = 2*Float64(self.horizontal)*(point.x-self._anchor.x)
        var dy = 2*Float64(self.vertical)*(point.y-self._anchor.y)
        if not linked:
            self.trial_width = _size(w,dx)
            self.trial_height = _size(h,dy)
            return
        # Project motion onto the source aspect ratio, using only the
        # grabbed axes. Round the longer side first, even on 1:N layers.
        var a = Float64(width if self.horizontal else 0)
        var b = Float64(height if self.vertical else 0)
        var amount = (a*dx+b*dy)/(a*a+b*b)
        var side = max(width,height)
        var before = w if width >= height else h
        var after = _size(before,amount*Float64(side))
        self.trial_width = w
        self.trial_height = h
        if after != before:
            self.trial_width = max(1,(width*after+side//2)//side)
            self.trial_height = max(1,(height*after+side//2)//side)

    def drag(mut self, point: InkSample, zoom: Float64, origin: PixelOrigin,
             width: Int, height: Int, w: Int, h: Int, linked: Bool,
             pen: Bool, begin: Bool, end: Bool, cancel: Bool) -> Bool:
        """Return true once on changed release. Never resample during motion."""
        if begin:
            if (not self.enabled or cancel or not point.valid() or not isfinite(zoom) or zoom <= 0
                    or (self.dragging and (self._pen or not pen))):
                return False
            self._pick(point,zoom,origin,width,height,w,h)
            self._anchor = point
            self._pen = pen
            self.dragging = True
        if not self.dragging or self._pen != pen or point.id != self._anchor.id:
            return False
        if cancel or not point.valid():
            self.dragging = False
            return False
        self._resize(point,width,height,w,h,linked)
        if not end:
            return False
        self.dragging = False
        return self.trial_width != w or self.trial_height != h
