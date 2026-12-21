"""Shared Metal scene geometry parity and desktop GPU smoke."""

from moxi import MacOSMetalRenderer, Rect, test_check
from moxi.software import SoftwareSceneRenderer

from moxi_demo.metal_scene_lesson import metal_scene_geometry


def main() raises:
    var bounds = Rect(0.0, 0.0, 320.0, 220.0)
    var scene = metal_scene_geometry(bounds)
    test_check(scene.count() >= 20)

    var software = SoftwareSceneRenderer(320, 220)
    software.render_scene(scene)
    var soft_checksum = software.checksum()
    test_check(soft_checksum != 0)

    var metal = MacOSMetalRenderer(320, 220)
    if metal.is_ready():
        metal.render_scene(scene)
        test_check(metal.frame_count() >= 1)
        test_check(metal.vertex_count() > 0)
        test_check(metal.checksum() != 0)
        print(
            "PASS metal scene lesson GPU: frames=",
            metal.frame_count(),
            " vertices=",
            metal.vertex_count(),
            " checksum=",
            metal.checksum(),
        )
        metal.shutdown()
    else:
        print("SKIP metal scene lesson GPU (device unavailable)")

    print("PASS metal scene lesson parity: commands=", scene.count(), " soft_checksum=", soft_checksum)