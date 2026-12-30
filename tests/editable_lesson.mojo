"""Portable and desktop editable lessons share one scene module."""
from std.testing import assert_equal, assert_true
from moxi import Rect, Scene, SoftwareSceneRenderer
from editable_showcase import EditableShowcase
from moxi_demo.editable_catalog import EditableHostedDemo
from moxi_demo.editable_lesson import (
    EDITABLE_CANVAS_ID,
    EDITABLE_SCENE_BANNER,
    editable_portable_body,
    editable_showcase_scene,
)


def scene_checksum(bounds: Rect, scene: Scene) raises -> Int:
    var renderer = SoftwareSceneRenderer(Int(bounds.width), Int(bounds.height))
    renderer.render_scene(scene)
    return renderer.checksum()


def main() raises:
    var bounds = Rect(0.0, 0.0, 640.0, 360.0)
    var desktop = EditableShowcase().scene(bounds)
    var hosted = EditableHostedDemo()
    var portable = hosted.scene(bounds, EDITABLE_CANVAS_ID)
    assert_equal(hosted.scene(bounds, -1).count(), 0)
    assert_true("Run" not in EDITABLE_SCENE_BANNER)
    var shared = editable_showcase_scene(bounds, EDITABLE_SCENE_BANNER)
    assert_equal(desktop.count(), portable.count())
    assert_equal(desktop.count(), shared.count())
    var desk_sum = scene_checksum(bounds, desktop)
    var host_sum = scene_checksum(bounds, portable)
    var mod_sum = scene_checksum(bounds, shared)
    assert_equal(desk_sum, host_sum)
    assert_equal(desk_sum, mod_sum)
    assert_true("editable_lesson.mojo" in editable_portable_body())
    print("PASS editable lesson parity: commands=", desktop.count(), " checksum=", desk_sum)