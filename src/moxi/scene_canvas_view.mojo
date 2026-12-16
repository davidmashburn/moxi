"""Drive a portable canvas view from a retained Metal window."""
from std.collections import List
from .canvas import CanvasView
from .column_view import ColumnView
from .component import Component
from .event import ACTION_KIND, POINTER_CANCEL_KIND, POINTER_DOWN_KIND, POINTER_MOVE_KIND, POINTER_UP_KIND
from .geometry import Point, Rect
from .metal import MetalSceneApp
from .scene import Scene
from .scene_canvas import SceneCanvas
from .view_leaf import Button


struct SceneCanvasView[View: CanvasView](Component, MetalSceneApp):
    var view: Self.View
    var buttons: List[Button]
    var pressed_button: Int
    var pointer: Point
    var down: Bool

    def __init__(out self):
        self.view = Self.View()
        self.buttons = List[Button]()
        self.pressed_button = -1
        self.pointer = Point(-1, -1)
        self.down = False

    def __init__(out self, *, copy: Self):
        self.view = copy.view
        self.buttons = copy.buttons.copy()
        self.pressed_button = copy.pressed_button
        self.pointer = copy.pointer
        self.down = copy.down

    def build(self, bounds: Rect) -> ColumnView:
        comptime if conforms_to(Self.View, Component):
            return self.view.build(bounds)
        else:
            var root = ColumnView(bounds, 0, 0)
            root.add_canvas(0, "", bounds.height)
            root.layout()
            return root^

    def scene(self, bounds: Rect) -> Scene:
        var canvas = SceneCanvas()
        self.view.draw(canvas, bounds)
        var scene = canvas.scene^
        canvas.scene = Scene()
        return scene^

    def button_at(self, point: Point) -> Int:
        for i in range(len(self.buttons) - 1, -1, -1):
            if self.buttons[i].bounds.contains(point):
                return self.buttons[i].id
        return -1

    def pointer_event(mut self, kind: Int32, point: Point):
        self.pointer = point
        if kind == POINTER_DOWN_KIND:
            self.down = True
            self.pressed_button = self.button_at(point)
        elif kind == POINTER_UP_KIND or kind == POINTER_CANCEL_KIND:
            self.down = False
            var pressed = self.pressed_button
            self.pressed_button = -1
            if pressed >= 0:
                if kind == POINTER_UP_KIND and self.button_at(point) == pressed:
                    self.view.input(ACTION_KIND, Int32(pressed), point.x, point.y)
                return
        if self.pressed_button < 0:
            self.view.input(kind, 0, point.x, point.y)

    def frame(mut self, bounds: Rect, pointer: Point, down: Bool, dt: Float32) -> Scene:
        # Also accept callers that drive frames with a sampled pointer.
        if down != self.down:
            self.pointer_event(Int32(POINTER_DOWN_KIND if down else POINTER_UP_KIND), pointer)
        elif pointer.x != self.pointer.x or pointer.y != self.pointer.y:
            self.pointer_event(POINTER_MOVE_KIND, pointer)
        var canvas = SceneCanvas()
        _ = self.view.frame(canvas, bounds, dt)
        self.buttons = canvas.buttons^
        canvas.buttons = List[Button]()
        var scene = canvas.scene^
        canvas.scene = Scene()
        return scene^
