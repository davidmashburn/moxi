"""Interior colors for the pixel gradient tool, in the original handle order."""
from moxi_vector.gradient_axis import GradientAxis
from moxi_vector.ink import InkSample
from moxi.pixel_gradient import GradientStop, MAX_INNER_STOPS


struct StopEditor(ImplicitlyCopyable):
    var expanded: Bool
    var count: Int
    var selected: Int
    var positions: SIMD[DType.uint8,MAX_INNER_STOPS]
    var colors: SIMD[DType.uint32,MAX_INNER_STOPS]
    var opacity: SIMD[DType.uint8,MAX_INNER_STOPS]

    def __init__(out self):
        self.expanded = False
        self.count = 0
        self.selected = 0
        self.positions = 0
        self.colors = 0
        self.opacity = 0

    def at(self, i: Int) -> Int:
        if i < 0:
            return 0
        if i >= self.count:
            return 100
        return Int(self.positions[i])

    def add(mut self, color: UInt32):
        if self.count == MAX_INNER_STOPS:
            return
        # Split immediately after the active stop. If that gap is one
        # percent wide, split the largest available interval instead.
        var slot = self.selected+1 if self.count else 0
        if self.at(slot)-self.at(slot-1) < 2:
            for i in range(self.count+1):
                if self.at(i)-self.at(i-1) > self.at(slot)-self.at(slot-1):
                    slot = i
        var position = (self.at(slot)+self.at(slot-1))//2
        for i in range(self.count,slot,-1):
            self.positions[i] = self.positions[i-1]
            self.colors[i] = self.colors[i-1]
            self.opacity[i] = self.opacity[i-1]
        self.selected = slot
        self.count += 1
        self.positions[slot] = UInt8(position)
        self.colors[slot] = color
        self.opacity[slot] = 100

    def remove(mut self):
        if not self.count:
            return
        self.count -= 1
        for i in range(self.selected,self.count):
            self.positions[i] = self.positions[i+1]
            self.colors[i] = self.colors[i+1]
            self.opacity[i] = self.opacity[i+1]
        self.selected = min(self.selected,max(0,self.count-1))

    def move(mut self, percent: Int):
        if self.count:
            var low = self.at(self.selected-1)+1
            var high = self.at(self.selected+1)-1
            self.positions[self.selected] = UInt8(min(high,max(low,percent)))

    def stops(self, reverse: Bool, alpha: Int) -> List[GradientStop]:
        var result = List[GradientStop](capacity=self.count)
        for j in range(self.count):
            var i = self.count-1-j if reverse else j
            var position = 100-self.at(i) if reverse else self.at(i)
            var a = UInt32((alpha*Int(self.opacity[i])+50)//100)
            result.append(GradientStop(position,(self.colors[i] & 0xFFFFFF00) | a))
        return result^


struct GradientHandles(ImplicitlyCopyable):
    """Arbitrate the guide and interior dots before either changes the preview."""
    var axis: GradientAxis
    var editor: StopEditor
    var _anchor: InkSample
    var _pen: Bool
    var _previous: Int
    var _original: Int

    def __init__(out self):
        self.axis = GradientAxis(InkSample(0,0,0),InkSample(0,0,0))
        self.editor = StopEditor()
        self._anchor = self.axis.start
        self._pen = False
        self._previous = 0
        self._original = 0

    def holding_stop(self) -> Bool:
        # An interior position is always in [1,99].
        return self._original != 0

    def dragging(self) -> Bool:
        return self.holding_stop() or self.axis.dragging()

    def cancel(mut self):
        if self.holding_stop():
            self.editor.move(self._original)
            self.editor.selected = self._previous
            self._original = 0
        self.axis.cancel()

    def _pick(self, point: InkSample, scale: Float64, reverse: Bool) -> Int:
        ref a = self.axis.start
        ref b = self.axis.end
        var dx = b.x-a.x
        var dy = b.y-a.y
        var x = point.x-a.x
        var y = point.y-a.y
        # The closest handle wins. Keep a band beside the dots where
        # a drag can still move a densely populated guide as a whole.
        var radius = 14/scale
        var best = min(radius*radius,x*x+y*y,(x-dx)*(x-dx)+(y-dy)*(y-dy))
        var hit = -1
        for i in range(self.editor.count):
            var t = Float64(self.editor.at(i))/100
            if reverse:
                t = 1-t
            var u = x-dx*t
            var v = y-dy*t
            var dist = u*u+v*v
            if dist < best:
                hit = i
                best = dist
        return hit

    def drag(mut self, point: InkSample, scale: Float64, pen: Bool, begin: Bool,
             end: Bool, cancel: Bool, reverse: Bool = False, fade: Bool = False) -> Bool:
        if begin:
            if cancel or not point.valid() or not scale > 0:
                return False
            if self.holding_stop() and (self._pen or not pen):
                return False
            if not self.axis.can_begin(pen):
                return False
            self.cancel()
            if not fade and self.editor.count:
                var hit = self._pick(point,scale,reverse)
                if hit >= 0:
                    self._anchor = point
                    self._pen = pen
                    self._previous = self.editor.selected
                    self._original = self.editor.at(hit)
                    self.editor.selected = hit
        if not self.holding_stop():
            return self.axis.drag(point,scale,pen,begin,end,cancel)
        if self._pen != pen or self._anchor.id != point.id:
            return False
        var dx = self.axis.end.x-self.axis.start.x
        var dy = self.axis.end.y-self.axis.start.y
        var size = dx*dx+dy*dy
        if cancel or not point.valid() or size < 1e-12:
            self.cancel()
            return False
        var dot = dx*(point.x-self._anchor.x)+dy*(point.y-self._anchor.y)
        var delta = dot/size * Float64(-100 if reverse else 100)
        var percent = min(Float64(100),max(Float64(0),Float64(self._original)+delta))
        self.editor.move(Int(percent+0.5))
        if not end:
            return False
        var changed = self.editor.at(self.editor.selected) != self._original
        self._original = 0
        return changed
