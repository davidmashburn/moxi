"""Shared Metal scene layout and geometry for desktop CLI and portable hosts."""

from moxi import Color, ColumnView, Point, Rect, Scene, default_panel_style, default_surface_style


comptime METAL_SCENE_CANVAS_ID = 1
comptime METAL_SCENE_LABEL_ID = 10


def metal_scene_desktop_body() -> String:
    return "Offscreen Metal renders the canvas scene below."


def metal_scene_portable_body() -> String:
    return (
        "Canvas geometry is shared with examples/metal_scene.mojo. "
        "Rebuild with pixi run ios-build metal-scene simulator."
    )


def build_metal_scene_column(
    bounds: Rect, body: String, bottom_reserved: Float32 = 0.0
) -> ColumnView:
    var wrap_width = bounds.width - 40.0
    if wrap_width < 0.0:
        wrap_width = 0.0
    var root = ColumnView(bounds, 20.0, 10.0)
    root.set_surface_style(default_surface_style())
    root.set_panel(
        0,
        Rect(
            bounds.x + 16.0,
            bounds.y + 16.0,
            bounds.width - 32.0,
            bounds.height - 32.0,
        ),
        default_panel_style(),
    )
    root.add_label(METAL_SCENE_LABEL_ID, "Metal scene component", 32.0)
    root.add_label(11, body, 0.0)
    root.set_preferred_width(11, wrap_width)
    root.set_wrap(11)
    root.set_intrinsic_height(11)
    root.layout()
    var body_bounds = root.bounds_for(11)
    var canvas_top = body_bounds.y + body_bounds.height + root.layout_spec.spacing
    var canvas_height = (
        bounds.y
        + bounds.height
        - canvas_top
        - root.layout_spec.padding
        - bottom_reserved
    )
    if canvas_height < 120.0:
        canvas_height = 120.0
    root.add_canvas(METAL_SCENE_CANVAS_ID, "Metal scene", canvas_height)
    root.layout()
    return root^


def metal_scene_geometry(bounds: Rect) -> Scene:
    var scene = Scene()
    scene.append_rounded_rect(
        1,
        bounds,
        Color(0.055, 0.085, 0.15, 1.0),
        16.0,
    )
    scene.append_text(
        2,
        "Metal scene",
        Rect(bounds.x + 22.0, bounds.y + 18.0, bounds.width - 44.0, 28.0),
        Color(0.82, 0.92, 1.0, 1.0),
    )
    for index in range(18):
        var x = bounds.x + 28.0 + Float32(index) * 14.0
        var top = bounds.y + 72.0
        var bottom = bounds.y + bounds.height - 24.0 - Float32(index % 5) * 18.0
        scene.append_line(
            100 + index,
            Point(x, top),
            Point(bounds.x + bounds.width - 28.0 - Float32(index) * 9.0, bottom),
            Color(0.25, 0.75, 1.0, 0.84),
            2.0,
        )
    return scene^