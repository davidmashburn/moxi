"""Contract test for the portable canvas SceneRenderer adapter."""

from std.testing import assert_equal, assert_true

from temporary_files import check_in_temporary_directory
from moxi import (
    CANVAS_RENDER_INVALID_BOUNDS,
    CANVAS_RENDER_UNBALANCED_CLIP,
    CANVAS_RENDER_UNBALANCED_LAYER,
    CanvasSceneRenderer,
    Color,
    Point,
    Rect,
    RasterImage,
    Scene,
    ScenePath,
    Transform,
)


def _check_bytes(data: Span[UInt8, _], expected: List[UInt8]) raises:
    assert_equal(len(data), len(expected))
    for i in range(len(expected)):
        assert_equal(data[i], expected[i])


def _check_png(data: Span[UInt8, _]) raises:
    # Validate framing, not the compressor's choice of encoded bytes.
    assert_true(len(data) >= 33)
    _check_bytes(data[:8], [137, 80, 78, 71, 13, 10, 26, 10])
    _check_bytes(data[8:16], [0, 0, 0, 13, 73, 72, 68, 82])  # IHDR
    _check_bytes(data[16:24], [0, 0, 0, 32, 0, 0, 0, 24])
    _check_bytes(data[24:29], [8, 2, 0, 0, 0])  # 8-bit RGB, non-interlaced

    # Each chunk carries a big-endian length, type, payload and CRC.
    var offset = 33
    var payload = 0
    while offset < len(data):
        assert_true(len(data) - offset >= 12)
        var size = 0
        var tag = 0
        for i in range(4):
            size = size * 256 + Int(data[offset + i])
            tag = tag * 256 + Int(data[offset + 4 + i])
        assert_true(size <= len(data) - offset - 12)
        offset += 12 + size
        if tag == 0x49444154:  # IDAT
            payload += size
        elif tag == 0x49454E44:  # IEND
            assert_true(payload > 0 and size == 0 and offset == len(data))
            return
    raise Error("PNG is missing IEND")


def _check_bmp(data: Span[UInt8, _]) raises:
    # The writer emits a 14-byte file header and a 40-byte BITMAPINFOHEADER.
    var pixel_offset = 54
    var row_stride = (32 * 3 + 3) // 4 * 4
    assert_equal(len(data), pixel_offset + row_stride * 24)
    _check_bytes(data[:2], [66, 77])
    for i in range(4):
        assert_equal(Int(data[2 + i]), (len(data) >> (8 * i)) & 255)
        assert_equal(Int(data[10 + i]), (pixel_offset >> (8 * i)) & 255)
    _check_bytes(data[14:18], [40, 0, 0, 0])
    _check_bytes(data[18:26], [32, 0, 0, 0, 24, 0, 0, 0])
    _check_bytes(data[26:34], [1, 0, 24, 0, 0, 0, 0, 0])  # Uncompressed RGB


def _check_renderer(root: String) raises:
    var background = Color(0.05, 0.05, 0.05, 1.0)
    var scene = Scene()
    scene.push_clip(1, Rect(2.0, 2.0, 6.0, 6.0))
    scene.append_rect(
        2,
        Rect(0.0, 0.0, 12.0, 12.0),
        Color(1.0, 0.0, 0.0, 1.0),
    )
    scene.pop_clip()
    scene.append_rounded_rect(
        3,
        Rect(10.0, 1.0, 8.0, 8.0),
        Color(0.0, 0.0, 1.0, 1.0),
        2.0,
    )
    scene.append_line(
        4,
        Point(1.0, 12.0),
        Point(8.0, 12.0),
        Color(0.0, 1.0, 0.0, 1.0),
        1.0,
    )
    scene.append_linear_gradient(
        5,
        Rect(10.0, 12.0, 12.0, 4.0),
        Point(10.0, 0.0),
        Point(22.0, 0.0),
        Color(0.0, 0.0, 0.0, 1.0),
        Color(1.0, 1.0, 1.0, 1.0),
    )
    scene.push_layer(6, Rect(20.0, 1.0, 3.0, 3.0), 0.5)
    scene.append_rect(
        7,
        Rect(20.0, 1.0, 3.0, 3.0),
        Color(1.0, 1.0, 0.0, 1.0),
    )
    scene.pop_layer()
    scene.append_transform(8, Transform().translated(24.0, 16.0))
    scene.append_rect(
        9,
        Rect(0.0, 0.0, 3.0, 3.0),
        Color(0.0, 1.0, 0.0, 1.0),
    )
    scene.reset_transform()
    scene.append_text(
        10,
        "fallback",
        Rect(0.0, 18.0, 8.0, 3.0),
        Color(1.0, 1.0, 1.0, 1.0),
    )
    scene.append_image(11, 101, Rect(8.0, 18.0, 8.0, 3.0))
    scene.append_bitmap(13, Rect(0.0, 0.0, 1.0, 1.0), RasterImage(1, 1))
    scene.append_path(
        12,
        "M0,0 L4,0 L4,4 Z",
        Rect(16.0, 18.0, 4.0, 4.0),
        Color(1.0, 0.0, 1.0, 1.0),
        Color(1.0, 1.0, 1.0, 1.0),
        1.0,
    )

    var renderer = CanvasSceneRenderer(32, 24, background)
    var capabilities = renderer.backend_capabilities()
    assert_true(capabilities.available)
    assert_true(capabilities.clipping)
    assert_true(renderer.width == 32)
    assert_true(renderer.height == 24)
    renderer.render_scene(scene)

    assert_true(renderer.frame_count == 1)
    assert_true(renderer.command_count == scene.count())
    assert_true(renderer.fallback_count == 4)
    assert_true(renderer.error_count() == 0)
    assert_true(renderer.checksum() > 0)

    # The red rectangle is clipped to (2, 2)-(8, 8).
    assert_true(renderer.pixel(1, 1).red < 0.2)
    assert_true(renderer.pixel(3, 3).red > 0.8)
    # The rounded rectangle, line, and gradient exercise the canvas primitives.
    assert_true(renderer.pixel(14, 5).blue > 0.8)
    assert_true(renderer.pixel(4, 12).green > 0.5)
    assert_true(renderer.pixel(21, 14).red > renderer.pixel(10, 14).red + 0.4)
    # The translated green rectangle lands at (24, 16)-(27, 19).
    assert_true(renderer.pixel(25, 17).green > 0.8)

    var bytes = renderer.rgba_bytes()
    assert_true(len(bytes) == 32 * 24 * 4)
    assert_true(bytes[0] > 0)
    var first_checksum = renderer.checksum()
    var png = root + "/scene.png"
    var bmp = root + "/scene.bmp"
    renderer.write_png(png)
    renderer.write_bmp(bmp)
    with open(png, "r") as image:
        var data = image.read_bytes()
        _check_png(data[:])
    with open(bmp, "r") as image:
        var data = image.read_bytes()
        _check_bmp(data[:])

    # Re-rendering must clear canvas state and remain deterministic.
    renderer.render_scene(scene)
    assert_true(renderer.frame_count == 2)
    assert_true(renderer.checksum() == first_checksum)

    var bad_clip = Scene()
    bad_clip.pop_clip(20)
    renderer.render_scene(bad_clip)
    assert_true(renderer.has_error())
    assert_true(renderer.error_count() == 1)
    assert_true(renderer.error_code() == CANVAS_RENDER_UNBALANCED_CLIP)
    assert_true(renderer.error_message().count_codepoints() > 0)

    var bad_bounds = Scene()
    bad_bounds.append_rect(
        21,
        Rect(0.0, 0.0, 0.0, 4.0),
        Color(1.0, 0.0, 0.0, 1.0),
    )
    renderer.render_scene(bad_bounds)
    assert_true(renderer.error_code() == CANVAS_RENDER_INVALID_BOUNDS)

    var bad_layer = Scene()
    bad_layer.push_layer(22, Rect(0.0, 0.0, 4.0, 4.0), 0.5)
    renderer.render_scene(bad_layer)
    assert_true(renderer.error_code() == CANVAS_RENDER_UNBALANCED_LAYER)

    print("Moxi canvas-renderer checksum: ", first_checksum)


def _check_inherited_clips() raises:
    var scene = Scene()
    var full = Rect(0, 0, 32, 32)
    scene.push_clip(1, Rect(8, 8, 8, 8))
    scene.push_layer(2, full, 0.5, True)
    scene.append_rect(3, full, Color(1, 0, 0, 1))
    scene.push_clip(4, Rect(8, 8, 4, 4))
    scene.push_layer(5, full, 1, True)
    scene.append_rect(6, full, Color(0, 1, 0, 1))
    scene.pop_layer()
    scene.pop_clip()
    scene.pop_layer()
    scene.append_rect(7, Rect(0, 14, 32, 2), Color(0, 0, 1, 1))
    scene.pop_clip()
    scene.append_rect(8, Rect(2, 2, 2, 2), Color(1, 1, 1, 1))

    var renderer = CanvasSceneRenderer(32, 32, Color(0, 0, 0, 1))
    for _ in range(2):
        renderer.render_scene(scene)
        assert_equal(renderer.error_count(), 0)
        # Both layers respect the outer clip, including after compositing.
        assert_true(renderer.pixel(4, 10).green < 0.01)
        assert_true(renderer.pixel(4, 10).red < 0.01)
        assert_true(renderer.pixel(4, 15).blue < 0.01)
        assert_true(renderer.pixel(10, 15).blue > 0.99)
        # The inner green fill leaves the red area beside it untouched.
        var inner = renderer.pixel(10, 10)
        var outer = renderer.pixel(13, 10)
        assert_true(inner.green > 0.49 and inner.green < 0.51)
        assert_true(inner.red < 0.01)
        assert_true(outer.red > 0.49 and outer.red < 0.51)
        assert_true(outer.green < 0.01)
        assert_true(renderer.pixel(3, 3).red > 0.99)


def _check_fill_sampling() raises:
    # An integer edge divides two pixels. In center-sampling mode it
    # covers exactly one of them, even under a non-unit scene transform.
    var scene = Scene()
    scene.append_transform(1, Transform(2, 0, 0, 2, 0, 0))
    var path = ScenePath()
    path.move_to(Point(1, 1))
    path.line_to(Point(4, 1))
    path.line_to(Point(4, 5))
    path.line_to(Point(1, 5))
    path.close()
    scene.append_typed_path(2, path, Color(1, 1, 1, 1), Color(0, 0, 0, 0), 0)
    scene.reset_transform()
    var renderer = CanvasSceneRenderer(16, 16, Color(0, 0, 0, 1))
    renderer.render_scene(scene)
    var ordinary = renderer.checksum()
    assert_true(renderer.pixel(8, 5).red > 0)
    scene.commands[1].center_sample_fill = True
    renderer.render_scene(scene)
    assert_equal(renderer.pixel(7, 5).red, Float32(1))
    assert_equal(renderer.pixel(8, 5).red, Float32(0))
    scene.commands[1].center_sample_fill = False
    renderer.render_scene(scene)
    assert_equal(renderer.checksum(), ordinary)


def main() raises:
    _check_fill_sampling()
    _check_inherited_clips()
    check_in_temporary_directory(_check_renderer)
    print("Moxi canvas-renderer test passed")
