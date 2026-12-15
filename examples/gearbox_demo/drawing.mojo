"""The same forked four-shaft mechanism rendered through native Moxi Scene."""

from std.collections import List
from std.math import sin, cos, sqrt, round
from moxi.geometry import Point, Rect
from moxi.scene import Scene, SceneCommand, SCENE_ROUNDED_RECT, SCENE_TEXT
from moxi.scene_text import SceneTextStyle
from moxi.style import Color
from .model import GearboxState, Transmission, Shaft, PI, TAU

comptime CASE = Color(0.075, 0.12, 0.14, 1)
comptime PLATE = Color(0.11, 0.17, 0.19, 1)
comptime RULE = Color(0.25, 0.32, 0.33, 1)
comptime PAPER = Color(0.91, 0.93, 0.88, 1)
comptime BRASS = Color(0.94, 0.68, 0.31, 1)
comptime STEEL = Color(0.57, 0.66, 0.66, 1)
comptime AQUA = Color(0.37, 0.82, 0.76, 1)
comptime VIOLET = Color(0.77, 0.68, 0.92, 1)
comptime CLEAR = Color(0, 0, 0, 0)


struct Wheel(ImplicitlyCopyable):
    var center: Point
    var radius: Float32

    def __init__(out self, center: Point, radius: Float32):
        self.center = center
        self.radius = radius


struct GearLayout:
    var wheels: List[Wheel]
    var unit: Float32

    def __init__(out self, bounds: Rect, transmission: Transmission):
        var drive = Float32(transmission.teeth(Shaft.INPUT))
        var idler = Float32(transmission.teeth(Shaft.IDLER))
        var output = Float32(transmission.teeth(Shaft.OUTPUT))
        var aux = Float32(transmission.teeth(Shaft.AUX))
        var top = (idler + output) / sqrt(Float32(2))
        var bottom = (idler + aux) / sqrt(Float32(2))
        var left = -idler - 2 * drive
        var right = max(top + output, bottom + aux)
        var upper = top + output
        var lower = bottom + aux
        self.unit = max(Float32(0), min((bounds.width - 140) / (right - left + 4), (bounds.height - 104) / (upper + lower + 4)))
        var cx = bounds.x + (bounds.width - 110 - (right + left) * self.unit) / 2
        var cy = bounds.y + (bounds.height + 76 + (upper - lower) * self.unit) / 2
        self.wheels = [
            Wheel(Point(cx + (-idler-drive) * self.unit, cy), drive * self.unit),
            Wheel(Point(cx, cy), idler * self.unit),
            Wheel(Point(cx + top * self.unit, cy - top * self.unit), output * self.unit),
            Wheel(Point(cx + bottom * self.unit, cy + bottom * self.unit), aux * self.unit),
        ]


def polar(center: Point, radius: Float32, angle: Float64) -> Point:
    return Point(center.x + radius * Float32(cos(angle)), center.y + radius * Float32(sin(angle)))


def circle(mut scene: Scene, center: Point, radius: Float32, fill: Color, stroke: Color = CLEAR, width: Float32 = 0):
    var bounds = Rect(center.x - radius, center.y - radius, 2 * radius, 2 * radius)
    var disc = SceneCommand(SCENE_ROUNDED_RECT, 0, bounds, fill)
    disc.set_corner_radius(radius)
    disc.set_stroke(stroke, width)
    scene.append(disc)


def text(mut scene: Scene, label: String, bounds: Rect, color: Color, size: Float32 = 14):
    var command = SceneCommand(SCENE_TEXT, 0, bounds, color)
    command.set_text(label)
    command.set_text_style(SceneTextStyle(size=size))
    scene.append(command)


def wheel_color(shaft: Shaft) -> Color:
    if shaft == Shaft.INPUT: return BRASS
    if shaft == Shaft.IDLER: return STEEL
    if shaft == Shaft.OUTPUT: return AQUA
    return VIOLET


def draw_wheel(mut scene: Scene, wheel: Wheel, teeth: Int, phase: Float64, color: Color, unit: Float32):
    var center = wheel.center
    var radius = wheel.radius
    circle(scene, center, radius - unit, color)
    for i in range(teeth):
        var angle = phase + TAU * Float64(i) / Float64(teeth)
        scene.append_line(0, polar(center, radius - 2 * unit, angle), polar(center, radius + 0.85 * unit, angle), color, Float32(PI) * unit)
    circle(scene, center, radius * 0.83, PLATE)
    circle(scene, center, radius * 0.73, PLATE, color, 1)
    for i in range(6):
        var angle = phase + TAU * Float64(i) / 6
        scene.append_line(0, polar(center, radius * 0.22, angle), polar(center, radius * 0.69, angle), color, radius * 0.085)
    circle(scene, center, radius * 0.24, color)
    circle(scene, center, radius * 0.12, CASE)
    circle(scene, polar(center, radius * 0.78, phase), max(Float32(2), unit), PAPER)


def draw_train(state: GearboxState, bounds: Rect) -> Scene:
    var scene = Scene()
    scene.append_rounded_rect(0, bounds, CASE, 10)
    text(scene, "Gearbox", Rect(bounds.x + 20, bounds.y + 8, 200, 38), PAPER, 28)
    text(scene, "Drag any gear to turn. Click either output gear to engage or release its clutch.", Rect(bounds.x + 20, bounds.y + 49, bounds.width - 40, 22), STEEL, 13)
    scene.append_line(0, Point(bounds.x + 20, bounds.y + 80), Point(bounds.x + bounds.width - 20, bounds.y + 80), RULE, 1)
    var layout = GearLayout(bounds, state.transmission)
    if layout.unit <= 0: return scene^
    for i in range(4):
        var shaft = Shaft(i)
        var wheel = layout.wheels[i]
        var scale = Float32(1) if state.is_engaged(shaft) else Float32(0.78)
        var color = wheel_color(shaft)
        var teeth = state.transmission.teeth(shaft)
        var phase = state.angle(shaft) + (PI / Float64(teeth) if shaft == Shaft.IDLER else 0)
        if scale < 1:
            circle(scene, wheel.center, wheel.radius, CASE, RULE, 2)
        draw_wheel(scene, Wheel(wheel.center, wheel.radius * scale), teeth, phase, color if scale == 1 else STEEL, layout.unit * scale)
        if shaft == Shaft.OUTPUT or shaft == Shaft.AUX:
            var x = wheel.center.x + wheel.radius + 10
            text(scene, String(shaft.name(), " / ", teeth, "T"), Rect(x, wheel.center.y - 18, 104, 20), color, 12)
            text(scene, "In mesh" if state.is_engaged(shaft) else "Free", Rect(x, wheel.center.y + 2, 104, 20), PAPER, 13)
        elif shaft == Shaft.IDLER:
            text(scene, String("IDLER / ", teeth, "T"), Rect(wheel.center.x - 78, wheel.center.y - wheel.radius - 25, 100, 20), color, 12)
        else:
            text(scene, String("INPUT / ", teeth, "T"), Rect(wheel.center.x - 35, wheel.center.y + wheel.radius + 8, 100, 20), color, 12)
    return scene^


def turns(angle: Float64) -> String:
    return String(round(angle / TAU * 1000) / 1000)
