"""Shared editable component layout and scene geometry for desktop and portable hosts."""

from moxi import Color, ColumnView, Point, Rect, Scene


comptime EDITABLE_TITLE_ID = 1
comptime EDITABLE_BODY_ID = 2
comptime EDITABLE_CANVAS_ID = 3

comptime EDITABLE_SCENE_BANNER = "Edit me · Run to rebuild"


def editable_desktop_body() -> String:
    return "This view and its scene come from the same Mojo source file."


def editable_portable_body() -> String:
    return (
        "Scene geometry is shared with the desktop Playground lesson. "
        "Edit src/moxi_demo/editable_lesson.mojo, then rebuild this simulator app "
        "(pixi run ios-build editable-showcase simulator). "
        "Live draft compile is macOS Playground only."
    )


def build_editable_column(bounds: Rect, body: String) -> ColumnView:
    var wrap_width = bounds.width - 40.0
    if wrap_width < 0.0:
        wrap_width = 0.0
    var root = ColumnView(bounds, 22.0, 10.0)
    root.add_label(EDITABLE_TITLE_ID, "Editable component", 34.0)
    root.add_label(EDITABLE_BODY_ID, body, 0.0)
    root.set_preferred_width(EDITABLE_BODY_ID, wrap_width)
    root.set_wrap(EDITABLE_BODY_ID)
    root.set_intrinsic_height(EDITABLE_BODY_ID)
    root.layout()
    var body_bounds = root.bounds_for(EDITABLE_BODY_ID)
    var canvas_top = body_bounds.y + body_bounds.height + root.layout_spec.spacing
    var canvas_height = bounds.y + bounds.height - canvas_top - root.layout_spec.padding
    if canvas_height < 120.0:
        canvas_height = 120.0
    root.add_canvas(
        EDITABLE_CANVAS_ID,
        "Editable scene canvas",
        canvas_height,
    )
    root.layout()
    return root^


def editable_showcase_scene(bounds: Rect, banner: String) -> Scene:
    var scene = Scene()
    scene.append_rounded_rect(
        1,
        bounds,
        Color(0.055, 0.09, 0.17, 1.0),
        18.0,
    )
    scene.append_text(
        2,
        banner,
        Rect(bounds.x + 24.0, bounds.y + 22.0, bounds.width - 48.0, 28.0),
        Color(0.80, 0.94, 1.0, 1.0),
    )
    for index in range(22):
        var x = bounds.x + 28.0 + Float32(index) * 12.0
        var y = bounds.y + bounds.height - 34.0 - Float32(index % 6) * 24.0
        scene.append_line(
            100 + index,
            Point(x, bounds.y + 74.0),
            Point(bounds.x + bounds.width - 30.0, y),
            Color(0.25, 0.78, 1.0, 0.78),
            2.0,
        )
    return scene^