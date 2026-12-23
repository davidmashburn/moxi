"""Gate E3 contract tests for typed paths and text metadata."""

from moxi import (
    CanvasSceneRenderer,
    Color,
    Point,
    Rect,
    Scene,
    ScenePath,
    SceneTextStyle,
    Transform,
    SoftwareSceneRenderer,
    SvgSceneRenderer,
    TEXT_ALIGN_CENTER,
    test_check,
)


def has_token(value: String, token: String) -> Bool:
    var last = value.count_codepoints() - token.count_codepoints()
    for index in range(last + 1):
        if value[codepoint=index:index + token.count_codepoints()] == token:
            return True
    return False


def check_polygon_fill() raises:
    # Two translucent triangles tile a rotated square. Opposite traversals
    # of the shared diagonal must neither skip nor double-blend a center.
    var scene = Scene()
    scene.append_transform(1, Transform(0, 1, -1, 0, 13, 2))
    scene.push_clip(2, Rect(3.75, 1, 9, 14))
    scene.push_layer(3, Rect(0, 0, 16, 16), 0.5)
    var clear = Color(0, 0, 0, 0)
    for half in range(2):
        var triangle = ScenePath()
        triangle.move_to(Point(0, 0))
        if half == 0:
            triangle.line_to(Point(11, 0))
        triangle.line_to(Point(11, 11))
        if half == 1:
            triangle.line_to(Point(0, 11))
        triangle.close()
        scene.append_typed_path(4 + half, triangle, Color(1, 0, 0, 0.5), clear, 0)
        scene.commands[len(scene.commands) - 1].set_opacity(0.5)
    scene.pop_layer()
    scene.pop_clip()
    scene.reset_transform()
    var surface = SoftwareSceneRenderer(16, 16)
    surface.render_scene(scene)
    for y in range(16):
        for x in range(16):
            var covered = 4 <= x and x < 13 and 2 <= y and y < 13
            test_check(surface.pixel(x, y).alpha == (Float32(0.125) if covered else Float32(0)))
    test_check(surface.rasterized_pixels == 99)

    # Four crossings on a row, including a repeated point and a notch.
    var path = ScenePath()
    path.move_to(Point(1, 1))
    for p in [Point(9, 1), Point(9, 9), Point(7, 9), Point(7, 3),
              Point(7, 3), Point(3, 3), Point(3, 9), Point(1, 9)]:
        path.line_to(p)
    path.close()
    var shape = Scene()
    shape.append_typed_path(1, path, Color(1, 0, 0, 1), clear, 0)
    surface.render_scene(shape)
    test_check(surface.rasterized_pixels == 40)
    test_check(surface.pixel(2, 6).alpha == 1 and surface.pixel(7, 6).alpha == 1)
    test_check(surface.pixel(5, 6).alpha == 0 and surface.pixel(5, 2).alpha == 1)


def check_offscreen_polygon_fill() raises:
    var red = Color(1, 0, 0, 1)
    var clear = Color(0, 0, 0, 0)
    # A move with no following line overflows under the transform. It must
    # not swallow the visible second subpath, which uses stroke fallback.
    var compound = ScenePath()
    compound.move_to(Point(3.4e38, 1))
    compound.move_to(Point(1, 2.5))
    compound.line_to(Point(5, 2.5))
    compound.line_to(Point(5, 6))
    compound.close()
    var fallback = Scene()
    fallback.append_transform(1, Transform(2, 0, 0, 1, 0, 0))
    fallback.append_typed_path(2, compound, red, clear, 0)
    var surface = SoftwareSceneRenderer(16, 8)
    surface.render_scene(fallback)
    test_check(surface.pixel(3, 2).alpha == 1)

    # The left edge crosses just to the left of x = y + 4. Expanding
    # from the far endpoint used to lose the whole on-screen offset.
    var far = Float32(1 << 60)
    var band = ScenePath()
    band.move_to(Point(-far, -far))
    band.line_to(Point(16, -far))
    band.line_to(Point(16, 8))
    band.line_to(Point(12, 8))
    band.close()
    var scene = Scene()
    scene.append_typed_path(1, band, red, clear, 0)
    surface.render_scene(scene)
    test_check(surface.rasterized_pixels == 68)
    for y in range(8):
        for x in range(16):
            test_check((surface.pixel(x, y).alpha == 1) == (x >= y + 4))

    # Both crossings at the lowest vertex must agree exactly, even
    # when the opposite endpoint is too far away to retain the offset.
    var tip = ScenePath()
    tip.move_to(Point(6, 2.5))
    tip.line_to(Point(far, 3.5))
    tip.line_to(Point(0, 6.5))
    tip.close()
    var wedge = Scene()
    wedge.append_typed_path(1, tip, red, clear, 0)
    surface.render_scene(wedge)
    for x in range(16):
        test_check(surface.pixel(x, 2).alpha == 0)
    test_check(surface.pixel(5, 3).alpha == 1)


def main() raises:
    check_offscreen_polygon_fill()
    check_polygon_fill()
    var path = ScenePath()
    path.move_to(Point(3.0, 3.0))
    path.line_to(Point(21.0, 3.0))
    path.quad_to(Point(24.0, 12.0), Point(21.0, 21.0))
    path.cubic_to(
        Point(18.0, 24.0),
        Point(6.0, 24.0),
        Point(3.0, 21.0),
    )
    path.close()
    test_check(path.is_valid())
    test_check(path.count() == 5)
    test_check(path.bounds.x == 3.0)
    test_check(path.bounds.width == 21.0)

    var scene = Scene()
    scene.append_typed_path(
        1,
        path,
        Color(0.2, 0.6, 1.0, 1.0),
        Color(1.0, 1.0, 1.0, 1.0),
        1.5,
    )
    scene.append_text_styled(
        2,
        "typed text",
        Rect(2.0, 2.0, 80.0, 20.0),
        Color(1.0, 1.0, 1.0, 1.0),
        SceneTextStyle(
            "Inter",
            18.0,
            600,
            True,
            TEXT_ALIGN_CENTER,
        ),
    )
    test_check(scene.command(0).has_typed_path)
    test_check(scene.command(0).typed_path.count() == 5)
    test_check(scene.command(1).has_text_style)
    test_check(scene.command(1).text_style.family == "Inter")

    var canvas = CanvasSceneRenderer(32, 32)
    canvas.render_scene(scene)
    test_check(canvas.fallback_count == 1)
    test_check(canvas.checksum() > 0)

    var isolated = Scene()
    isolated.push_layer(3, Rect(0.0, 0.0, 32.0, 32.0), 0.5, True)
    isolated.append_rect(
        4,
        Rect(2.0, 2.0, 20.0, 20.0),
        Color(1.0, 0.0, 0.0, 1.0),
    )
    isolated.append_rect(
        5,
        Rect(8.0, 8.0, 20.0, 20.0),
        Color(0.0, 0.0, 1.0, 1.0),
    )
    isolated.pop_layer()
    var isolated_canvas = CanvasSceneRenderer(32, 32)
    isolated_canvas.render_scene(isolated)
    test_check(isolated_canvas.error_count() == 0)
    test_check(isolated_canvas.pixel(4, 4).red > 0.4)
    test_check(isolated_canvas.pixel(12, 12).blue > 0.2)
    var isolated_software = SoftwareSceneRenderer(32, 32)
    isolated_software.render_scene(isolated)
    test_check(isolated_software.pixel(4, 4).red > 0.4)
    test_check(isolated_software.pixel(12, 12).blue > 0.2)

    var svg = SvgSceneRenderer(32, 32)
    svg.render_scene(scene)
    test_check(has_token(svg.markup(), "Q "))
    test_check(has_token(svg.markup(), "font-family=\"Inter\""))
    print("Moxi typed scene contract test passed")
