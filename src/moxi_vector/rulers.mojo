"""Session construction lines. Storage and snap cost are independent of artwork."""
from std.math import isfinite
from .ink import InkSample
from .visibility import InkBounds

comptime MAX_GUIDES = 32


@fieldwise_init
struct GuideAction(ImplicitlyCopyable, Equatable):
    var value: Int
    comptime NONE = Self(0)
    comptime VERTICAL = Self(1)
    comptime HORIZONTAL = Self(2)
    comptime MOVE = Self(3)
    comptime REMOVE = Self(4)


@fieldwise_init
struct GuideLine(ImplicitlyCopyable):
    var vertical: Bool
    var position: Float64

    def visible(self, view: InkBounds) -> Bool:
        return (view.x0 <= self.position <= view.x1 if self.vertical else
                view.y0 <= self.position <= view.y1)

    def coordinate(self, p: InkSample) -> Float64:
        return p.x if self.vertical else p.y


struct Rulers(Movable):
    var lines: List[GuideLine]
    var tool: GuideAction
    var active: Bool
    var index: Int
    var draft: GuideLine
    var offset: Float64
    var view: InkBounds

    def __init__(out self):
        self.lines = List[GuideLine]()
        self.tool = GuideAction.NONE
        self.active = False
        self.index = -1
        self.draft = GuideLine(False,0)
        self.offset = 0
        self.view = InkBounds.empty()

    def cancel(mut self):
        self.active = False
        self.index = -1
        self.tool = GuideAction.NONE

    def can_use(self, tool: GuideAction) -> Bool:
        if tool == GuideAction.MOVE or tool == GuideAction.REMOVE:
            return len(self.lines) > 0
        return (tool == GuideAction.VERTICAL or tool == GuideAction.HORIZONTAL) and len(self.lines) < MAX_GUIDES

    def arm(mut self, tool: GuideAction):
        var next = self.tool != tool and self.can_use(tool)
        self.cancel()
        if next:
            self.tool = tool

    def nearest(self, point: InkSample, scale: Float64, radius: Float64,
                axis: GuideAction = GuideAction.NONE) -> Int:
        if not (self.view.valid() and point.valid() and 1e-6 <= scale <= 1e6
                and isfinite(radius) and radius >= 0):
            return -1
        var best = -1
        var limit = radius
        for i in range(len(self.lines)):
            var line = self.lines[i]
            if axis != GuideAction.NONE and line.vertical != (axis == GuideAction.VERTICAL):
                continue
            var distance = abs(line.coordinate(point)-line.position)*scale
            # Among equal distances prefer the last line drawn on screen.
            if distance <= limit and line.visible(self.view):
                best = i
                limit = distance
        return best

    def snap(self, mut point: InkSample, scale: Float64, radius: Float64) -> Bool:
        var x = self.nearest(point,scale,radius,GuideAction.VERTICAL)
        var y = self.nearest(point,scale,radius,GuideAction.HORIZONTAL)
        if x >= 0:
            point.x = self.lines[x].position
        if y >= 0:
            point.y = self.lines[y].position
        return x >= 0 or y >= 0

    def begin(mut self, point: InkSample, scale: Float64) -> Bool:
        if (self.active or not self.can_use(self.tool) or not point.valid()
                or not self.view.valid() or not 1e-6 <= scale <= 1e6):
            return False
        self.offset = 0
        if self.tool == GuideAction.VERTICAL or self.tool == GuideAction.HORIZONTAL:
            self.index = -1
            self.draft = GuideLine(self.tool == GuideAction.VERTICAL,0)
            self.draft.position = self.draft.coordinate(point)
        else:
            self.index = self.nearest(point,scale,16)
            if self.index < 0:
                return False
            self.draft = self.lines[self.index]
            self.offset = self.draft.position-self.draft.coordinate(point)
        self.active = True
        return True

    def drag(mut self, point: InkSample, end: Bool):
        if not self.active:
            return
        if not point.valid() or not self.view.valid():
            self.cancel()
            return
        var p = self.draft.coordinate(point)+self.offset
        if self.tool != GuideAction.REMOVE:
            var lo = self.view.x0 if self.draft.vertical else self.view.y0
            var hi = self.view.x1 if self.draft.vertical else self.view.y1
            self.draft.position = max(lo,min(p,hi))
        if not end:
            return
        if self.tool == GuideAction.REMOVE:
            for i in range(self.index,len(self.lines)-1):
                self.lines[i] = self.lines[i+1]
            _ = self.lines.pop()
        elif self.index < 0:
            self.lines.append(self.draft)
        else:
            self.lines[self.index] = self.draft
        self.cancel()
