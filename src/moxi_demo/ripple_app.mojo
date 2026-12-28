"""Ripple Tank's screen, interaction state and per-frame behavior on every host."""

from moxi.app_host import is_button_press
from moxi.canvas import Canvas, CanvasView
from moxi.column_view import ColumnView
from moxi.component import Component
from moxi.event import (
    POINTER_CANCEL_KIND, POINTER_DOWN_KIND, POINTER_MOVE_KIND, POINTER_UP_KIND,
    TOUCH_BEGIN_KIND, TOUCH_UPDATE_KIND, TOUCH_END_KIND,
)
from moxi.geometry import Point, Rect
from moxi.palette import Color
from moxi.view_leaf import Button
from .ripple_tank import RippleTank


comptime CENTER_DROP = 303
comptime NO_TOUCH = -1
comptime INSTANT_WAVE_AGE = Float32(0.3)


@fieldwise_init
struct RippleLabel(ImplicitlyCopyable):
    var id: Int
    var text: String
    var inset: Float32
    var y: Float32
    var height: Float32
    var size: Float32
    var color: Color

    def draw[Screen: Canvas](self, mut screen: Screen, safe: Rect, bold: Bool):
        var bounds = Rect(safe.x + self.inset, safe.y + self.y, safe.width - 2 * self.inset, self.height)
        screen.label(self.id, self.text, bounds, self.size, bold, self.color)


struct RippleApp[touch_layout: Bool](CanvasView, Component):
    var tank: RippleTank
    var bounds: Rect
    var pointer: Point
    var touch_id: Int32

    def __init__(out self):
        self.tank = RippleTank()
        self.bounds = Rect(0, 0, 0, 0)
        self.pointer = Point(-1, -1)
        self.touch_id = NO_TOUCH

    @staticmethod
    def header() -> Tuple[RippleLabel, RippleLabel]:
        comptime if Self.touch_layout:
            return (
                RippleLabel(301, "Ripple Tank", 24, 3, 42, 32, Color(199.0 / 255, 240.0 / 255, 1, 1)),
                RippleLabel(302, "Touch the water. Hold or drag to make waves.", 24, 46, 24, 15,
                            Color(154.0 / 255, 206.0 / 255, 216.0 / 255, 1)),
            )
        else:
            return (
                RippleLabel(2, "RIPPLE TANK", 22, 11, 40, 32, Color(0.78, 0.94, 1, 1)),
                RippleLabel(3, "HOVER: SLOW WAVES   HOLD/DRAG: DENSE", 22, 50, 21, 14,
                            Color(0.38, 0.68, 0.78, 1)),
            )

    def build(self, bounds: Rect) -> ColumnView:
        var root = ColumnView(bounds, 20.0, 10.0)
        root.add_label(1, "Metal water table", 32.0)
        root.add_canvas(2, "Ripple tank", bounds.height - 80.0)
        root.layout()
        return root^

    @staticmethod
    def tank_bounds(safe: Rect) -> Rect:
        comptime if Self.touch_layout:
            return Rect(safe.x, safe.y, safe.width, safe.height - 56)
        else:
            return safe

    def draw[C: Canvas](self, mut canvas: C, bounds: Rect):
        var title, hint = Self.header()
        canvas.begin(bounds, Color(7.0 / 255, 20.0 / 255, 33.0 / 255, 1))
        title.draw(canvas, bounds, True)
        hint.draw(canvas, bounds, False)
        var basin = self.tank.basin(Self.tank_bounds(bounds))
        if basin.width > 1 and basin.height > 1:
            comptime if Self.touch_layout:
                canvas.fill_rect(basin, Color(8.0 / 255, 41.0 / 255, 49.0 / 255, 1))
            else:
                canvas.vertical_gradient(basin, Color(0.025, 0.16, 0.20, 1), Color(0.018, 0.055, 0.12, 1))
            self.tank.draw_basin(canvas, basin)
            comptime if Self.touch_layout:
                canvas.button(Button(CENTER_DROP, "Drop in center",
                                     Rect(basin.x, bounds.y + bounds.height - 57, basin.width, 44)),
                              Color(22.0 / 255, 72.0 / 255, 88.0 / 255, 1),
                              Color(211.0 / 255, 247.0 / 255, 1, 1), 12)
        canvas.end()

    def prime_host_input(mut self, bounds: Rect):
        self.bounds = Self.tank_bounds(bounds)

    def frame[C: Canvas](mut self, mut canvas: C, bounds: Rect, dt: Float32) -> Bool:
        self.bounds = Self.tank_bounds(bounds)
        var basin = self.tank.basin(self.bounds)
        var down = self.touch_id != NO_TOUCH
        if basin.width > 1 and basin.height > 1:
            self.tank.advance(self.bounds, self.pointer, down, dt)
        self.draw(canvas, bounds)
        return down or self.tank.active()

    def input(mut self, kind: Int32, id: Int32, x: Float32, y: Float32):
        var basin = self.tank.basin(self.bounds)
        var point = Point(x, y)
        if id == CENTER_DROP and is_button_press(kind, x):
            comptime if Self.touch_layout:
                self.tank.emit(
                    Point(basin.x + basin.width * 0.5, basin.y + basin.height * 0.5),
                    Float32(1.0),
                    INSTANT_WAVE_AGE,
                )
            else:
                self.tank.emit(Point(basin.x + basin.width * 0.5, basin.y + basin.height * 0.5), 1)
        elif (
            (kind == TOUCH_END_KIND or kind == POINTER_UP_KIND)
            and self.touch_id == NO_TOUCH
            and basin.contains(point)
        ):
            # Simulator taps may deliver only the release when the paint host eats began.
            comptime if Self.touch_layout:
                self.tank.emit(point, Float32(1.0), INSTANT_WAVE_AGE)
            else:
                self.tank.emit(point, Float32(1.0))
        elif (kind == TOUCH_BEGIN_KIND or kind == POINTER_DOWN_KIND) and self.touch_id == NO_TOUCH and basin.contains(point):
            self.touch_id = id
            self.pointer = point
            # Both ends of a tap can arrive before the next frame.
            self.tank.advance(self.bounds, point, True, 0)
        elif kind == POINTER_CANCEL_KIND and self.touch_id == NO_TOUCH:
            self.pointer = Point(-1, -1)
        elif kind == POINTER_MOVE_KIND and self.touch_id == NO_TOUCH:
            comptime if not Self.touch_layout:
                self.pointer = point
        elif id == self.touch_id:
            if kind == TOUCH_UPDATE_KIND or kind == POINTER_MOVE_KIND:
                self.pointer = point
            elif kind == TOUCH_END_KIND or kind == POINTER_UP_KIND or kind == POINTER_CANCEL_KIND:
                self.touch_id = NO_TOUCH
                self.pointer = Point(-1, -1)
                self.tank.advance(self.bounds, self.pointer, False, 0)
                comptime if not Self.touch_layout:
                    if kind == POINTER_UP_KIND:
                        self.pointer = point


comptime DesktopRippleApp = RippleApp[False]
comptime TouchRippleApp = RippleApp[True]
