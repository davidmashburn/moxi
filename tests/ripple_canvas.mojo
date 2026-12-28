"""Exercise touch presentation through the retained canvas and mouse event path."""
from std.testing import assert_equal, assert_true
from moxi.accessibility import ACTION_PRESS, ACTION_INCREMENT
from moxi.app_host import SEMANTIC_ACTION
from moxi.event import POINTER_DOWN_KIND, POINTER_UP_KIND, POINTER_CANCEL_KIND
from moxi.geometry import Point, Rect
from moxi.scene import SCENE_PATH, SCENE_LINEAR_GRADIENT, Scene
from moxi.scene_canvas_view import SceneCanvasView
from moxi_demo.ripple_app import CENTER_DROP, DesktopRippleApp, TouchRippleApp


def circles(scene: Scene, center: Point, corner: Bool) raises -> Int:
    var count = 0
    for cmd in scene.commands:
        if cmd.kind == SCENE_PATH:
            var box = cmd.typed_path.bounds
            var x = center.x
            var y = center.y
            if corner:
                x += Float32(-3 if count % 2 == 0 else 3)
                y += Float32(-3 if count < 2 else 3)
            assert_true(abs(box.x + box.width / 2 - x) < 0.001)
            assert_true(abs(box.y + box.height / 2 - y) < 0.001)
            assert_true(abs(box.width - box.height) < 0.001)
            count += 1
    return count


def main() raises:
    var app = SceneCanvasView[TouchRippleApp]()
    var bounds = Rect(0, 62, 402, 778)
    var outside = Point(-1, -1)
    for _ in range(100):
        _ = app.frame(bounds, outside, False, 1.0 / 60)
    assert_equal(len(app.buttons), 1)
    var hit = app.buttons[0].bounds
    var button = Point(hit.x + hit.width / 2, hit.y + hit.height / 2)
    var basin = app.view.tank.basin(app.view.bounds)
    var center = Point(basin.x + basin.width / 2, basin.y + basin.height / 2)
    # Release outside and cancellation both suppress the control action.
    app.pointer_event(POINTER_DOWN_KIND, button)
    app.pointer_event(POINTER_UP_KIND, outside)
    app.pointer_event(POINTER_DOWN_KIND, button)
    app.pointer_event(POINTER_CANCEL_KIND, outside)
    assert_true(not app.view.tank.active())
    # A complete mouse click between frames still delivers the action.
    app.pointer_event(POINTER_DOWN_KIND, button)
    app.pointer_event(POINTER_UP_KIND, button)
    var scene = app.frame(bounds, button, False, 0)
    for _ in range(12):
        scene = app.frame(bounds, button, False, 1.0 / 60)
    assert_equal(circles(scene, center, False), 1)
    for _ in range(100):
        _ = app.frame(bounds, outside, False, 1.0 / 60)
    var corner = Point(basin.x + 3, basin.y + 3)
    app.pointer_event(POINTER_DOWN_KIND, corner)
    app.pointer_event(POINTER_UP_KIND, corner)
    for _ in range(12):
        scene = app.frame(bounds, corner, False, 1.0 / 60)
    assert_equal(circles(scene, Point(basin.x, basin.y), True), 4)

    for _ in range(100):
        _ = app.frame(bounds, outside, False, 1.0 / 60)
    app.view.input(SEMANTIC_ACTION, CENTER_DROP, ACTION_INCREMENT, 0)
    assert_true(not app.view.tank.active())
    app.view.input(SEMANTIC_ACTION, CENTER_DROP, ACTION_PRESS, 0)
    assert_true(app.view.tank.active())

    var desktop = SceneCanvasView[DesktopRippleApp]()
    scene = desktop.frame(bounds, outside, False, 0)
    var gradients = 0
    for cmd in scene.commands:
        if cmd.kind == SCENE_LINEAR_GRADIENT:
            gradients += 1
    assert_equal(gradients, 1)
    assert_equal(len(desktop.buttons), 0)
    print("Ripple Tank retained-canvas interaction tests passed")
