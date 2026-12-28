"""The drag is transient. Only the final editable path enters history."""
from moxi import app_host as h
from moxi import tool_icons as icons
from moxi_vector.ink import InkSample
from moxi_vector.shapes import ShapeKind, shape_path
from moxi_vector.bezier import BezierPath
from pen import draw_path

comptime SHAPE_FIRST = 144
comptime SHAPE_COUNT = 4
comptime SHAPE_EQUAL = SHAPE_FIRST + SHAPE_COUNT
comptime SHAPE_FILL = SHAPE_EQUAL + 1


struct ShapeTool(Movable):
    var kind: ShapeKind
    var equal: Bool
    var filled: Bool
    var active: Bool
    var origin: InkSample
    var path: BezierPath

    def __init__(out self):
        self.kind = ShapeKind.ELLIPSE
        self.equal = False
        self.filled = True
        self.active = False
        self.origin = InkSample(0,0,0)
        self.path = BezierPath()

    def begin(mut self, point: InkSample) -> Bool:
        self.origin = point
        self.path = BezierPath()
        self.active = True
        return True

    def update(mut self, point: InkSample, scale: Float32) raises:
        var dx = abs(point.x-self.origin.x)
        var dy = abs(point.y-self.origin.y)
        var side = max(dx,dy) if self.equal else min(dx,dy)
        if not point.valid() or side*Float64(scale) < 2:
            self.path = BezierPath()
            return
        self.path = shape_path(self.kind, self.origin.x, self.origin.y, point.x, point.y,
                               self.equal, corner_radius=side/5)

    def cancel(mut self):
        self.active = False
        self.path = BezierPath()

    def preview(self, x: Float32, y: Float32, scale: Float32, color: UInt32, width: Float64):
        draw_path(self.path, x, y, scale, color, width, self.filled)

    def action(mut self, id: Int):
        if id == SHAPE_EQUAL:
            self.equal = not self.equal
        elif id == SHAPE_FILL:
            self.filled = not self.filled
        elif SHAPE_FIRST <= id < SHAPE_FIRST + SHAPE_COUNT:
            self.kind = ShapeKind(id - SHAPE_FIRST)

    def controls(self, left: Float32, bottom: Float32, rail: Float32, idle: Bool,
                 panel: UInt32, paper: UInt32, accent: UInt32, chrome: UInt32):
        var y = bottom-47
        h.rect(left-8, y-8, rail+16, 62, 14, chrome)
        var step = (rail+4)/Float32(SHAPE_COUNT+2)
        for i in range(SHAPE_COUNT+2):
            var id = SHAPE_FIRST+i
            var chosen = self.kind.value == i
            var name = String("Rectangle")
            var icon = String(icons.RECTANGLE)
            if i == ShapeKind.ROUNDED_RECTANGLE.value:
                name = "Rounded rectangle"
                icon = icons.ROUNDED_RECTANGLE
            elif i == ShapeKind.ELLIPSE.value:
                name = "Ellipse"
                icon = icons.ELLIPSE
            elif i == ShapeKind.STAR.value:
                name = "Star"
                icon = icons.STAR
            elif id == SHAPE_EQUAL:
                name = "Equal sides"
                icon = icons.CONSTRAIN
                chosen = self.equal
            elif id == SHAPE_FILL:
                name = "Filled shape" if self.filled else "Outlined shape"
                icon = icons.FILLED if self.filled else icons.OUTLINE
                chosen = self.filled
            h.button(Int32(id), left+Float32(i)*step, y, step-4, 44, name, icon,
                     h.STYLE_TOOL, accent if chosen else panel, chrome if chosen else paper, 14)
            h.control_state(Int32(id), idle, chosen)
