"""Page-space handles for a two-point gradient preview."""
from .ink import InkSample


comptime _IDLE = 0
comptime _START = 1
comptime _END = 2
comptime _MOVE = 3
comptime _DRAW = 4
comptime _RADIUS = 22


def _distance2(a: InkSample, b: InkSample) -> Float64:
    var dx = a.x-b.x
    var dy = a.y-b.y
    return dx*dx+dy*dy


struct GradientAxis(ImplicitlyCopyable):
    """Only an accepted release changes the preview's source coordinates.

    Pointer ids identify gestures, including overlapping pen and touch
    streams. Anchor deltas preserve the offset of a grab near a handle.
    """
    var start: InkSample
    var end: InkSample
    var _a: InkSample
    var _b: InkSample
    var _anchor: InkSample
    var _pen: Bool
    var _grip: Int

    def __init__(out self, start: InkSample, end: InkSample):
        self.start = start
        self.end = end
        self._a = start
        self._b = end
        self._anchor = start
        self._pen = False
        self._grip = _IDLE

    def dragging(self) -> Bool:
        return self._grip != _IDLE

    def can_begin(self, pen: Bool) -> Bool:
        return not self.dragging() or (pen and not self._pen)

    def cancel(mut self):
        if self.dragging():
            self.start = self._a
            self.end = self._b
            self._grip = _IDLE

    def _pick(self, point: InkSample, scale: Float64) -> Int:
        var a = _distance2(self.start,point)
        var b = _distance2(self.end,point)
        var radius = _RADIUS/scale
        if min(a,b) <= radius*radius:
            return _START if a < b else _END
        var dx = self.end.x-self.start.x
        var dy = self.end.y-self.start.y
        var size = dx*dx+dy*dy
        var x = point.x-self.start.x
        var y = point.y-self.start.y
        var dot = x*dx+y*dy
        var cross = x*dy-y*dx
        if dot > 0 and dot < size and cross*cross <= radius*radius*size:
            return _MOVE
        return _DRAW

    def drag(mut self, point: InkSample, scale: Float64, pen: Bool,
             begin: Bool, end: Bool, cancel: Bool) -> Bool:
        """Return True exactly once per changed, valid gradient."""
        if begin:
            if cancel or not point.valid() or not scale > 0:
                return False
            if not self.can_begin(pen):
                return False
            self.cancel()
            self._anchor = point
            self._pen = pen
            self._a = self.start
            self._b = self.end
            self._grip = self._pick(point,scale)
        if not self.dragging() or self._pen != pen or self._anchor.id != point.id:
            return False
        if cancel or not point.valid():
            self.cancel()
            return False
        var dx = point.x-self._anchor.x
        var dy = point.y-self._anchor.y
        if self._grip == _DRAW:
            self.start = self._anchor
            self.end = point
        else:
            if self._grip != _END:
                self.start.x = self._a.x+dx
                self.start.y = self._a.y+dy
            if self._grip != _START:
                self.end.x = self._b.x+dx
                self.end.y = self._b.y+dy
        if not end:
            return False
        if (not self.start.valid() or not self.end.valid() or _distance2(self.start,self.end) < 1e-12
                or (not _distance2(self.start,self._a) and not _distance2(self.end,self._b))):
            self.cancel()
            return False
        self._grip = _IDLE
        return True
