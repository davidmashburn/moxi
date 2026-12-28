"""Interactive line-fractal state and renderer-neutral canvas contract.

This module ports the useful center of Xilem's ``interactive_paint`` example:
editable generator geometry, turtle presets, baseline transforms, hit testing,
and incremental fractal expansion.  A host supplies the small canvas painter
interface; the state itself remains independent of a native renderer.
"""

from std.collections import List
from std.math import cos, sin, sqrt
from std.memory import bitcast
from std.time import perf_counter_ns

from moxi.component import Component
from moxi.controls_basic import ButtonControl, CheckboxControl
from moxi.controls_text import TextInputControl, TextInputState
from moxi.event import (
    CLICK_KIND,
    COMPOSITION_END_KIND,
    COMPOSITION_UPDATE_KIND,
    DRAG_BEGIN_KIND,
    DRAG_UPDATE_KIND,
    DROP_KIND,
    FRAME_TICK_KIND,
    KEY_ENTER,
    KEY_DOWN_KIND,
    POINTER_CANCEL_KIND,
    POINTER_DOWN_KIND,
    POINTER_MOVE_KIND,
    POINTER_UP_KIND,
    TEXT_INPUT_KIND,
    Event,
)
from moxi.geometry import Point, Rect
from moxi.segment_canvas import (
    CanvasLineSegment as FractalSegment,
    SegmentCanvasPainter as FractalCanvasPainter,
)
from moxi.layout import ALIGN_CENTER, ALIGN_STRETCH, JUSTIFY_START
from moxi.natural import Natural
from moxi.raster import RasterImage
from moxi.scene import Scene
from moxi.style import Color, default_button_style, default_label_style, default_panel_style, default_surface_style
from moxi.column_view import ColumnView


comptime FRACTAL_CANVAS_WIDTH: Float32 = 920.0
comptime FRACTAL_CANVAS_HEIGHT: Float32 = 620.0
comptime FRACTAL_PREVIEW_X: Float32 = 40.0
comptime FRACTAL_PREVIEW_Y: Float32 = 24.0
comptime FRACTAL_PREVIEW_WIDTH: Float32 = 840.0
comptime FRACTAL_PREVIEW_HEIGHT: Float32 = 560.0
comptime FRACTAL_HANDLE_RADIUS: Float32 = 8.0
comptime FRACTAL_BASELINE_RADIUS: Float32 = 9.5
comptime FRACTAL_NESTED_ENDPOINT_RADIUS: Float32 = 4.5
comptime FRACTAL_NESTED_HIT_TOLERANCE: Float32 = 3.0
comptime FRACTAL_HIT_RADIUS: Float32 = 14.0
comptime FRACTAL_RENDER_BATCH: Int = 384
comptime _FRACTAL_ANCESTOR_CACHE_SIZE: Int = 256
comptime FRACTAL_DOUBLE_CLICK_SECONDS: Float32 = 0.30
comptime FRACTAL_PRESET_GRID_COLUMNS: Int = 4
comptime FRACTAL_PRESET_TARGET_WIDTH: Float32 = 560.0
comptime FRACTAL_PRESET_TARGET_HEIGHT: Float32 = 250.0
comptime FRACTAL_PRESET_TARGET_CENTER_X: Float32 = 350.0
comptime FRACTAL_PRESET_TARGET_CENTER_Y: Float32 = 150.0
comptime FRACTAL_PI: Float32 = 3.14159265358979323846

comptime FRACTAL_CLASSIC_COUNT: Int = 13
comptime FRACTAL_GROUP_CLASSIC: Int = 0
comptime FRACTAL_GROUP_EXPERIMENT: Int = 1
comptime FRACTAL_PRESET_COUNT: Int = 27

comptime FRACTAL_PANEL_ID: Int = 3000
comptime FRACTAL_SCROLL_ID: Int = 3001
comptime FRACTAL_TITLE_ID: Int = 3002
comptime FRACTAL_STATUS_ID: Int = 3003
comptime FRACTAL_CLASSIC_LABEL_ID: Int = 3004
comptime FRACTAL_CLASSIC_GRID_ID: Int = 3005
comptime FRACTAL_EXPERIMENT_LABEL_ID: Int = 3006
comptime FRACTAL_EXPERIMENT_GRID_ID: Int = 3007
comptime FRACTAL_RESET_ID: Int = 3008
comptime FRACTAL_CONTROL_ROW_ID: Int = 3009
comptime FRACTAL_DEPTH_LABEL_ID: Int = 3010
comptime FRACTAL_DEPTH_DOWN_ID: Int = 3011
comptime FRACTAL_DEPTH_INPUT_ID: Int = 3012
comptime FRACTAL_DEPTH_UP_ID: Int = 3013
comptime FRACTAL_GUIDES_ID: Int = 3014
comptime FRACTAL_RANDOM_ID: Int = 3015
comptime FRACTAL_HELP_ID: Int = 3016
comptime FRACTAL_STATUS_PRESET_ID: Int = 3017
comptime FRACTAL_STATUS_DEPTH_ID: Int = 3018
comptime FRACTAL_STATUS_SEGMENTS_ID: Int = 3019
comptime FRACTAL_PRESETS_ID: Int = 3020
comptime FRACTAL_OPTIONS_ID: Int = 3021
comptime FRACTAL_GROUP_ROW_ID: Int = 3022
comptime FRACTAL_OPTIONS_ROW_ID: Int = 3023
comptime FRACTAL_NARROW_DEPTH_ROW_ID: Int = 3024
comptime FRACTAL_PRESET_BUTTON_BASE: Int = 3100
comptime FRACTAL_CANVAS_ID: Int = 3200

comptime FRACTAL_TARGET_NONE: Int = -1
comptime FRACTAL_TARGET_ENDPOINT_BASE: Int = 100
comptime FRACTAL_TARGET_GENERATOR_BASE: Int = 200
comptime FRACTAL_TARGET_BASELINE_POINT_BASE: Int = 400
comptime FRACTAL_TARGET_GENERATOR_SHAPE: Int = 500
comptime FRACTAL_TARGET_BASELINE: Int = 501


struct FractalLocalSegment(ImplicitlyCopyable):
    """A generator segment in normalized baseline coordinates."""

    var start: Point
    var end: Point

    def __init__(out self, start: Point, end: Point):
        self.start = start
        self.end = end


struct FractalGeometry(ImplicitlyCopyable):
    """Editable generator scaffold and its independently movable baseline."""

    var generator_points: List[Point]
    var baseline_start: Point
    var baseline_end: Point
    var endpoint0_docked: Bool
    var endpoint1_docked: Bool

    def __init__(out self):
        self.generator_points = List[Point]()
        self.generator_points.append(Point(0.0, 0.0))
        self.generator_points.append(Point(1.0, 0.0))
        self.baseline_start = Point(0.0, 0.0)
        self.baseline_end = Point(1.0, 0.0)
        self.endpoint0_docked = True
        self.endpoint1_docked = True

    def __init__(out self, *, copy: Self):
        self.generator_points = copy.generator_points.copy()
        self.baseline_start = copy.baseline_start
        self.baseline_end = copy.baseline_end
        self.endpoint0_docked = copy.endpoint0_docked
        self.endpoint1_docked = copy.endpoint1_docked

    def clone(self) -> FractalGeometry:
        var result = FractalGeometry()
        result.generator_points = self.generator_points.copy()
        result.baseline_start = self.baseline_start
        result.baseline_end = self.baseline_end
        result.endpoint0_docked = self.endpoint0_docked
        result.endpoint1_docked = self.endpoint1_docked
        return result^

    def point_count(self) -> Int:
        return len(self.generator_points)


def fractal_preset_name(index: Int) -> String:
    """Return the checked-in name for one of the 27 reference presets."""
    if index == 0:
        return "Koch Curve"
    if index == 1:
        return "Anti-Koch Inlet"
    if index == 2:
        return "Cesaro 70"
    if index == 3:
        return "Cesaro 85"
    if index == 4:
        return "Minkowski Sausage"
    if index == 5:
        return "Minkowski Mirror"
    if index == 6:
        return "Levy C"
    if index == 7:
        return "Dragon Fold"
    if index == 8:
        return "Terdragon"
    if index == 9:
        return "Arrowhead"
    if index == 10:
        return "Gosper Seed"
    if index == 11:
        return "Hilbert U"
    if index == 12:
        return "Peano Serpent"
    if index == 13:
        return "Lightning"
    if index == 14:
        return "Canyon"
    if index == 15:
        return "Sawblade"
    if index == 16:
        return "Harbor Steps"
    if index == 17:
        return "Crown"
    if index == 18:
        return "Orbit Hook"
    if index == 19:
        return "Metro Weave"
    if index == 20:
        return "Trident"
    if index == 21:
        return "Needle Fern"
    if index == 22:
        return "Ribbon Fold"
    if index == 23:
        return "Wave Tank"
    if index == 24:
        return "Catapult"
    if index == 25:
        return "Switchback"
    return "Kite Spine"


def fractal_preset_group(index: Int) -> Int:
    """Return classic or experimental grouping for a preset."""
    return FRACTAL_GROUP_CLASSIC if index < FRACTAL_CLASSIC_COUNT else FRACTAL_GROUP_EXPERIMENT


def _preset_commands(index: Int) -> String:
    if index == 1:
        return "F-F++F-F"
    if index == 2 or index == 3:
        return "F+F--F+F"
    if index == 4:
        return "F+F-F-FF+F+F-F"
    if index == 5:
        return "F-F+F+FF-F-F+F"
    if index == 6:
        return "F-F"
    if index == 7:
        return "F+F"
    if index == 8 or index == 9:
        return "F+F-F"
    if index == 10:
        return "A-B--B+A++AA+B-"
    if index == 11:
        return "F+F-F"
    if index == 12:
        return "FF+F+F+FF-F-F+FF"
    if index == 15:
        return "F+F-F+F-F+F"
    if index == 16:
        return "FF+F-F+FF--F+F"
    if index == 17:
        return "F+F-F+F--F+F"
    if index == 18:
        return "F+F++F--F-F"
    if index == 19:
        return "F+F-F-F+FF-F+F"
    if index == 20:
        return "F+F--F++F--F+F"
    if index == 21:
        return "F+F-F+F++F-F"
    if index == 22:
        return "F-F+F++F-F"
    if index == 23:
        return "F+F-F--F+F++F-F"
    if index == 24:
        return "F++F-F+F--F"
    if index == 25:
        return "FF-F+F-F+FF+F-F"
    return "F+F+F--F-F"


def _preset_angle(index: Int) -> Float32:
    if index == 1:
        return 60.0
    if index == 2:
        return 70.0
    if index == 3:
        return 85.0
    if index == 4 or index == 5 or index == 6 or index == 7:
        return 90.0
    if index == 8:
        return 120.0
    if index == 9:
        return 60.0
    if index == 10:
        return 60.0
    if index == 11 or index == 12:
        return 90.0
    if index == 15:
        return 60.0
    if index == 16:
        return 90.0
    if index == 17:
        return 72.0
    if index == 18:
        return 45.0
    if index == 19:
        return 90.0
    if index == 20:
        return 60.0
    if index == 21:
        return 36.0
    if index == 22:
        return 72.0
    if index == 23:
        return 45.0
    if index == 24:
        return 60.0
    if index == 25:
        return 90.0
    return 72.0


def _point_preset_points(index: Int) -> List[Point]:
    var result = List[Point]()
    if index == 0:
        result.append(Point(160.0, 150.0))
        result.append(Point(260.0, 150.0))
        result.append(Point(310.0, 85.0))
        result.append(Point(360.0, 150.0))
        result.append(Point(460.0, 150.0))
    elif index == 13:
        result.append(Point(170.0, 150.0))
        result.append(Point(235.0, 125.0))
        result.append(Point(285.0, 190.0))
        result.append(Point(350.0, 110.0))
        result.append(Point(415.0, 165.0))
        result.append(Point(480.0, 145.0))
    else:
        result.append(Point(170.0, 155.0))
        result.append(Point(245.0, 155.0))
        result.append(Point(285.0, 215.0))
        result.append(Point(350.0, 95.0))
        result.append(Point(415.0, 215.0))
        result.append(Point(455.0, 155.0))
        result.append(Point(530.0, 155.0))
    return result^


def _distance(a: Point, b: Point) -> Float32:
    var dx = a.x - b.x
    var dy = a.y - b.y
    return Float32(sqrt(dx * dx + dy * dy))


def _geometry_from_points(points: List[Point]) -> FractalGeometry:
    var result = FractalGeometry()
    result.generator_points = points.copy()
    if len(result.generator_points) == 0:
        result.generator_points.append(Point(0.0, 0.0))
    if len(result.generator_points) == 1:
        result.generator_points.append(
            Point(result.generator_points[0].x + 1.0, result.generator_points[0].y)
        )
    result.baseline_start = result.generator_points[0]
    result.baseline_end = result.generator_points[len(result.generator_points) - 1]
    result.endpoint0_docked = True
    result.endpoint1_docked = True
    return result^


def _normalized_points(
    points: List[Point],
    baseline_start: Point,
    baseline_end: Point,
) -> List[Point]:
    var result = List[Point]()
    if len(points) < 2:
        result.append(Point(0.0, 0.0))
        result.append(Point(1.0, 0.0))
        return result^
    var dx = baseline_end.x - baseline_start.x
    var dy = baseline_end.y - baseline_start.y
    var length_squared = dx * dx + dy * dy
    if length_squared <= 0.000001:
        result.append(Point(0.0, 0.0))
        result.append(Point(1.0, 0.0))
        return result^
    for index in range(len(points)):
        var offset_x = points[index].x - baseline_start.x
        var offset_y = points[index].y - baseline_start.y
        var local_x = (offset_x * dx + offset_y * dy) / length_squared
        var local_y = (dx * offset_y - dy * offset_x) / length_squared
        result.append(Point(local_x, local_y))
    return result^


def _map_local(start: Point, end: Point, local: Point) -> Point:
    var dx = end.x - start.x
    var dy = end.y - start.y
    return Point(
        start.x + dx * local.x - dy * local.y,
        start.y + dy * local.x + dx * local.y,
    )


def _geometry_from_turtle(commands: String, angle_degrees: Float32) -> FractalGeometry:
    var turn = angle_degrees * FRACTAL_PI / 180.0
    var heading: Float32 = 0.0
    var raw = List[Point]()
    raw.append(Point(0.0, 0.0))
    for index in range(commands.count_codepoints()):
        var glyph = String(commands[codepoint=index:index + 1])
        if glyph == "+":
            heading += turn
        elif glyph == "-":
            heading -= turn
        elif glyph == " " or glyph == "\n" or glyph == "\t":
            pass
        else:
            var last = raw[len(raw) - 1]
            raw.append(
                Point(last.x + cos(heading), last.y + sin(heading))
            )
    if len(raw) < 2 or _distance(raw[0], raw[len(raw) - 1]) <= 0.0001:
        var first = raw[0]
        raw.append(Point(first.x + 1.0, first.y))

    var baseline_start = raw[0]
    var baseline_end = raw[len(raw) - 1]
    var local = _normalized_points(raw, baseline_start, baseline_end)
    var min_x: Float32 = 1000000000.0
    var max_x: Float32 = -1000000000.0
    var min_y: Float32 = 1000000000.0
    var max_y: Float32 = -1000000000.0
    for index in range(len(local)):
        if local[index].x < min_x:
            min_x = local[index].x
        if local[index].x > max_x:
            max_x = local[index].x
        if local[index].y < min_y:
            min_y = local[index].y
        if local[index].y > max_y:
            max_y = local[index].y
    var local_width = max_x - min_x
    var local_height = max_y - min_y
    if local_width < 1.0:
        local_width = 1.0
    if local_height < 0.3:
        local_height = 0.3
    var scale = FRACTAL_PRESET_TARGET_WIDTH / local_width
    var height_scale = FRACTAL_PRESET_TARGET_HEIGHT / local_height
    if height_scale < scale:
        scale = height_scale
    if scale > 360.0:
        scale = 360.0

    var mapped = List[Point]()
    for index in range(len(local)):
        mapped.append(Point(local[index].x * scale, local[index].y * scale))
    min_x = 1000000000.0
    max_x = -1000000000.0
    min_y = 1000000000.0
    max_y = -1000000000.0
    for index in range(len(mapped)):
        if mapped[index].x < min_x:
            min_x = mapped[index].x
        if mapped[index].x > max_x:
            max_x = mapped[index].x
        if mapped[index].y < min_y:
            min_y = mapped[index].y
        if mapped[index].y > max_y:
            max_y = mapped[index].y
    var offset_x = FRACTAL_PRESET_TARGET_CENTER_X - (min_x + max_x) * 0.5
    var offset_y = FRACTAL_PRESET_TARGET_CENTER_Y - (min_y + max_y) * 0.5
    for index in range(len(mapped)):
        mapped[index].x += offset_x
        mapped[index].y += offset_y
    return _geometry_from_points(mapped)


def fractal_preset_geometry(index: Int) -> FractalGeometry:
    """Construct an editable geometry for a named reference preset."""
    var safe_index = index
    if safe_index < 0 or safe_index >= FRACTAL_PRESET_COUNT:
        safe_index = 0
    if safe_index == 0 or safe_index == 13 or safe_index == 14:
        return _geometry_from_points(_point_preset_points(safe_index))
    return _geometry_from_turtle(
        _preset_commands(safe_index),
        _preset_angle(safe_index),
    )


def _local_segments(geometry: FractalGeometry) -> List[FractalLocalSegment]:
    var normalized = _normalized_points(
        geometry.generator_points,
        geometry.baseline_start,
        geometry.baseline_end,
    )
    var result = List[FractalLocalSegment]()
    if len(normalized) < 2:
        return result^
    for index in range(len(normalized) - 1):
        result.append(FractalLocalSegment(normalized[index], normalized[index + 1]))
    return result^


def _point_to_segment_distance(point: Point, start: Point, end: Point) -> Float32:
    var dx = end.x - start.x
    var dy = end.y - start.y
    var length_squared = dx * dx + dy * dy
    if length_squared <= 0.000001:
        return _distance(point, start)
    var t = ((point.x - start.x) * dx + (point.y - start.y) * dy) / length_squared
    if t < 0.0:
        t = 0.0
    if t > 1.0:
        t = 1.0
    return _distance(point, Point(start.x + dx * t, start.y + dy * t))


def _sync_docked(mut geometry: FractalGeometry):
    if len(geometry.generator_points) < 2:
        return
    if geometry.endpoint0_docked:
        geometry.generator_points[0] = geometry.baseline_start
    if geometry.endpoint1_docked:
        geometry.generator_points[len(geometry.generator_points) - 1] = geometry.baseline_end


def _transform_between_baselines(
    points: List[Point],
    old_start: Point,
    old_end: Point,
    new_start: Point,
    new_end: Point,
) -> List[Point]:
    var local = _normalized_points(points, old_start, old_end)
    var result = List[Point]()
    for index in range(len(local)):
        result.append(_map_local(new_start, new_end, local[index]))
    return result^


def _apply_drag(
    start_geometry: FractalGeometry,
    target: Int,
    delta: Point,
) -> FractalGeometry:
    var geometry = start_geometry.clone()
    if target >= FRACTAL_TARGET_ENDPOINT_BASE and target < FRACTAL_TARGET_GENERATOR_BASE:
        var base_index = target - FRACTAL_TARGET_ENDPOINT_BASE
        var point_index = 0 if base_index == 0 else len(geometry.generator_points) - 1
        geometry.generator_points[point_index] = Point(
            start_geometry.generator_points[point_index].x + delta.x,
            start_geometry.generator_points[point_index].y + delta.y,
        )
        var base = geometry.baseline_start if base_index == 0 else geometry.baseline_end
        var docked = _distance(geometry.generator_points[point_index], base) <= FRACTAL_BASELINE_RADIUS
        if docked:
            geometry.generator_points[point_index] = base
        if base_index == 0:
            geometry.endpoint0_docked = docked
        else:
            geometry.endpoint1_docked = docked
    elif target >= FRACTAL_TARGET_GENERATOR_BASE and target < FRACTAL_TARGET_BASELINE_POINT_BASE:
        var point_index = target - FRACTAL_TARGET_GENERATOR_BASE
        if point_index >= 0 and point_index < len(geometry.generator_points):
            var point = start_geometry.generator_points[point_index]
            geometry.generator_points[point_index] = Point(
                point.x + delta.x,
                point.y + delta.y,
            )
            if point_index == 0:
                geometry.endpoint0_docked = False
            elif point_index == len(geometry.generator_points) - 1:
                geometry.endpoint1_docked = False
            _sync_docked(geometry)
    elif target >= FRACTAL_TARGET_BASELINE_POINT_BASE and target < FRACTAL_TARGET_GENERATOR_SHAPE:
        var base_index = target - FRACTAL_TARGET_BASELINE_POINT_BASE
        var new_start = start_geometry.baseline_start
        var new_end = start_geometry.baseline_end
        if base_index == 0:
            new_start = Point(new_start.x + delta.x, new_start.y + delta.y)
        else:
            new_end = Point(new_end.x + delta.x, new_end.y + delta.y)
        geometry.baseline_start = new_start
        geometry.baseline_end = new_end
        geometry.generator_points = _transform_between_baselines(
            start_geometry.generator_points,
            start_geometry.baseline_start,
            start_geometry.baseline_end,
            new_start,
            new_end,
        )
        _sync_docked(geometry)
    elif target == FRACTAL_TARGET_GENERATOR_SHAPE:
        for index in range(len(geometry.generator_points)):
            geometry.generator_points[index].x = start_geometry.generator_points[index].x + delta.x
            geometry.generator_points[index].y = start_geometry.generator_points[index].y + delta.y
        geometry.endpoint0_docked = False
        geometry.endpoint1_docked = False
    elif target == FRACTAL_TARGET_BASELINE:
        geometry.baseline_start = Point(
            start_geometry.baseline_start.x + delta.x,
            start_geometry.baseline_start.y + delta.y,
        )
        geometry.baseline_end = Point(
            start_geometry.baseline_end.x + delta.x,
            start_geometry.baseline_end.y + delta.y,
        )
        for index in range(len(geometry.generator_points)):
            geometry.generator_points[index].x = start_geometry.generator_points[index].x + delta.x
            geometry.generator_points[index].y = start_geometry.generator_points[index].y + delta.y
        _sync_docked(geometry)
    return geometry^


def _geometry_equal(left: FractalGeometry, right: FractalGeometry) -> Bool:
    if left.baseline_start.x != right.baseline_start.x or left.baseline_start.y != right.baseline_start.y:
        return False
    if left.baseline_end.x != right.baseline_end.x or left.baseline_end.y != right.baseline_end.y:
        return False
    if left.endpoint0_docked != right.endpoint0_docked or left.endpoint1_docked != right.endpoint1_docked:
        return False
    if len(left.generator_points) != len(right.generator_points):
        return False
    for index in range(len(left.generator_points)):
        if left.generator_points[index].x != right.generator_points[index].x:
            return False
        if left.generator_points[index].y != right.generator_points[index].y:
            return False
    return True


def _random_line_color(start: Point, end: Point) -> Color:
    # Mix the endpoints' Float32 bits so rendering the same line in a later
    # frame gives it the same color without maintaining random generator state.
    var bits = bitcast[DType.uint32](start.x) * 2654435761
    bits = (bits ^ bitcast[DType.uint32](start.y)) * 2654435761
    bits ^= bitcast[DType.uint32](end.x)
    bits = bits * 2246822519 ^ bitcast[DType.uint32](end.y)
    bits = (bits ^ (bits >> 16)) * 3266489917
    bits ^= bits >> 16
    comptime scale = Float32(0.55 / 255)
    return Color(
        0.20 + Float32(bits & 255) * scale,
        0.20 + Float32((bits >> 8) & 255) * scale,
        0.20 + Float32((bits >> 16) & 255) * scale,
        1.0,
    )


def _append_scene_circle(
    mut scene: Scene,
    id: Int,
    center: Point,
    radius: Float32,
    fill: Color,
):
    """Represent a canvas circle with the portable rounded-rect primitive."""
    scene.append_rounded_rect(
        id,
        Rect(
            center.x - radius,
            center.y - radius,
            radius * 2.0,
            radius * 2.0,
        ),
        fill,
        radius,
    )


def _append_scene_docked_endpoint(
    mut scene: Scene,
    id: Int,
    center: Point,
    red_active: Bool,
):
    """Add the layered endpoint affordance used by the canvas painter."""
    var outer = Color(184.0 / 255.0, 49.0 / 255.0, 90.0 / 255.0, 1.0)
    var inner = Color(87.0 / 255.0, 140.0 / 255.0, 201.0 / 255.0, 1.0)
    var ring = Color(250.0 / 255.0, 227.0 / 255.0, 235.0 / 255.0, 1.0)
    if red_active:
        outer = Color(87.0 / 255.0, 140.0 / 255.0, 201.0 / 255.0, 1.0)
        inner = Color(184.0 / 255.0, 49.0 / 255.0, 90.0 / 255.0, 1.0)
        ring = Color(230.0 / 255.0, 238.0 / 255.0, 250.0 / 255.0, 1.0)
    _append_scene_circle(scene, id, center, FRACTAL_BASELINE_RADIUS, outer)
    _append_scene_circle(
        scene,
        id + 1,
        center,
        FRACTAL_BASELINE_RADIUS - 1.0,
        ring,
    )
    _append_scene_circle(
        scene,
        id + 2,
        center,
        FRACTAL_NESTED_ENDPOINT_RADIUS,
        inner,
    )


@fieldwise_init
struct FractalBranchRun(ImplicitlyCopyable):
    """Consecutive levels that take the same child in the active path."""

    var branch: Int
    var count: Int


struct FractalCursor(ImplicitlyCopyable):
    """Stream pixel-sized leaves in generator order with bounded geometry storage."""

    var depth: Natural
    var level: Natural
    var address: List[FractalBranchRun]
    var replay_run: Int
    var replay_offset: Int
    var segment: FractalSegment
    var leaf: FractalSegment
    var emitted: Natural
    var finished: Bool
    # A bounded ancestor ring accelerates adjacent leaves without retaining
    # output geometry or growing a stack with the requested depth.
    var ancestors: List[FractalSegment]
    var ancestor_next: Int
    var ancestor_count: Int

    def __init__(out self, depth: Natural, start: Point, end: Point):
        self.depth = depth
        self.level = Natural()
        self.address = List[FractalBranchRun]()
        self.replay_run = 0
        self.replay_offset = 0
        self.segment = FractalSegment(start, end)
        self.leaf = self.segment
        self.emitted = Natural()
        self.finished = False
        self.ancestors = List[FractalSegment]()
        self.ancestor_next = 0
        self.ancestor_count = 0

    def __init__(out self, *, copy: Self):
        self.depth = copy.depth
        self.level = copy.level
        self.replay_run = copy.replay_run
        self.replay_offset = copy.replay_offset
        self.address = copy.address.copy()
        self.segment = copy.segment
        self.leaf = copy.leaf
        self.emitted = copy.emitted
        self.finished = copy.finished
        self.ancestors = copy.ancestors.copy()
        self.ancestor_next = copy.ancestor_next
        self.ancestor_count = copy.ancestor_count

    def _append_branch(mut self, branch: Int):
        var last = len(self.address) - 1
        if last >= 0 and self.address[last].branch == branch and self.address[last].count < Int.MAX:
            self.address[last].count += 1
        else:
            self.address.append(FractalBranchRun(branch, 1))

    def _advance_to_sibling(mut self, branches: Int, start: Point, end: Point):
        if branches <= 1:
            self.finished = True
            return
        var rewind = 1
        while len(self.address) > 0 and self.address[len(self.address) - 1].branch == branches - 1:
            var exhausted = self.address.pop()
            rewind = min(rewind + min(exhausted.count, _FRACTAL_ANCESTOR_CACHE_SIZE),
                         _FRACTAL_ANCESTOR_CACHE_SIZE + 1)
        if len(self.address) == 0:
            self.finished = True
            return
        var last = len(self.address) - 1
        var sibling = self.address[last].branch + 1
        self.address[last].count -= 1
        if self.address[last].count == 0:
            _ = self.address.pop()
        self._append_branch(sibling)
        if rewind <= self.ancestor_count:
            self.replay_run = len(self.address) - 1
            self.replay_offset = self.address[self.replay_run].count - 1
            for _ in range(rewind):
                self.level.decrement()
            self.ancestor_next = (self.ancestor_next - rewind + _FRACTAL_ANCESTOR_CACHE_SIZE) % _FRACTAL_ANCESTOR_CACHE_SIZE
            self.segment = self.ancestors[self.ancestor_next]
            self.ancestor_count -= rewind
        else:
            self.level = Natural()
            self.segment = FractalSegment(start, end)
            self.replay_run = 0
            self.replay_offset = 0
            self.ancestor_next = 0
            self.ancestor_count = 0

    def step(mut self, ref local: List[FractalLocalSegment], start: Point, end: Point) -> Bool:
        if self.finished:
            return False
        var dx = self.segment.end.x - self.segment.start.x
        var dy = self.segment.end.y - self.segment.start.y
        if dx * dx + dy * dy < 1.0 or self.level == self.depth or len(local) == 0:
            self.leaf = self.segment
            self.emitted.increment()
            self._advance_to_sibling(len(local), start, end)
            return True
        self.level.increment()
        var branch = 0
        if self.replay_run < len(self.address):
            branch = self.address[self.replay_run].branch
            self.replay_offset += 1
            if self.replay_offset == self.address[self.replay_run].count:
                self.replay_run += 1
                self.replay_offset = 0
        else:
            self._append_branch(0)
            self.replay_run = len(self.address)
        var child = local[branch]
        if self.ancestor_next == len(self.ancestors):
            self.ancestors.append(self.segment)
        else:
            self.ancestors[self.ancestor_next] = self.segment
        self.ancestor_next = (self.ancestor_next + 1) % _FRACTAL_ANCESTOR_CACHE_SIZE
        self.ancestor_count = min(self.ancestor_count + 1, _FRACTAL_ANCESTOR_CACHE_SIZE)
        var origin = self.segment.start
        self.segment = FractalSegment(
            Point(origin.x + dx * child.start.x - dy * child.start.y,
                  origin.y + dy * child.start.x + dx * child.start.y),
            Point(origin.x + dx * child.end.x - dy * child.end.y,
                  origin.y + dy * child.end.x + dx * child.end.y),
        )
        return False


struct FractalState(Component):
    """A complete Moxi component for the interactive line fractal explorer."""

    var depth: Natural
    var depth_input: TextInputState
    var show_guides: Bool
    var random_colors: Bool
    var presets_open: Bool
    var options_open: Bool
    var picker_group: Int
    var preset_id: Int
    var geometry: FractalGeometry
    var local_segments: List[FractalLocalSegment]
    var rendered_segments: List[FractalSegment]
    var cursor: FractalCursor
    var raster: RasterImage
    var coordinate_overflow: Bool
    var endpoint0_revealed: Bool
    var endpoint1_revealed: Bool
    var drag_target: Int
    var drag_anchor: Point
    var drag_position: Point
    var drag_start_geometry: FractalGeometry
    var dragging: Bool
    var last_click_endpoint: Int
    var last_click_position: Point
    var last_click_age: Float32
    var fixed_artboard: Bool

    def __init__(out self, fixed_artboard: Bool = False):
        self.fixed_artboard = fixed_artboard
        self.depth = Natural(5)
        self.depth_input = TextInputState("5")
        self.show_guides = True
        self.random_colors = False
        self.presets_open = False
        self.options_open = False
        self.picker_group = FRACTAL_GROUP_CLASSIC
        self.preset_id = 0
        self.geometry = fractal_preset_geometry(0)
        self.local_segments = List[FractalLocalSegment]()
        self.rendered_segments = List[FractalSegment]()
        self.cursor = FractalCursor(self.depth, self.geometry.baseline_start, self.geometry.baseline_end)
        self.raster = RasterImage()
        self.coordinate_overflow = False
        self.endpoint0_revealed = False
        self.endpoint1_revealed = False
        self.drag_target = FRACTAL_TARGET_NONE
        self.drag_anchor = Point(0.0, 0.0)
        self.drag_position = Point(0.0, 0.0)
        self.drag_start_geometry = self.geometry.clone()
        self.dragging = False
        self.last_click_endpoint = -1
        self.last_click_position = Point(0.0, 0.0)
        self.last_click_age = FRACTAL_DOUBLE_CLICK_SECONDS + 1.0
        self.reset_render_progress()

    def __init__(out self, *, copy: Self):
        self.depth = copy.depth
        self.depth_input = copy.depth_input
        self.show_guides = copy.show_guides
        self.random_colors = copy.random_colors
        self.presets_open = copy.presets_open
        self.options_open = copy.options_open
        self.picker_group = copy.picker_group
        self.preset_id = copy.preset_id
        self.geometry = copy.geometry.copy()
        self.local_segments = copy.local_segments.copy()
        self.rendered_segments = copy.rendered_segments.copy()
        self.cursor = copy.cursor
        self.raster = copy.raster
        self.coordinate_overflow = copy.coordinate_overflow
        self.endpoint0_revealed = copy.endpoint0_revealed
        self.endpoint1_revealed = copy.endpoint1_revealed
        self.drag_target = copy.drag_target
        self.drag_anchor = copy.drag_anchor
        self.drag_position = copy.drag_position
        self.drag_start_geometry = copy.drag_start_geometry.copy()
        self.dragging = copy.dragging
        self.last_click_endpoint = copy.last_click_endpoint
        self.last_click_position = copy.last_click_position
        self.last_click_age = copy.last_click_age
        self.fixed_artboard = copy.fixed_artboard

    def build(self, bounds: Rect) -> ColumnView:
        var inset: Float32 = 8 if bounds.width < 850 else 16
        var root = ColumnView(bounds, inset, 0)
        root.set_surface_style(default_surface_style())
        var panel_width = max(bounds.width - 2 * inset, 0.0)
        var panel_height = max(bounds.height - 2 * inset, 0.0)
        root.set_panel(0, Rect(bounds.x + inset, bounds.y + inset, panel_width, panel_height), default_panel_style())
        root.set_clip_to_bounds()
        var panel = root.add_column(FRACTAL_PANEL_ID, panel_height, 6, 0)
        root.set_clip_children(panel)
        var content = root.add_portal_to(panel, FRACTAL_SCROLL_ID, max(panel_height - 12, 0.0), 12, 8, 0)
        root.set_accessibility_label(content, "Fractal explorer content")
        var status_text = self.estimated_segments_label()
        var narrow_header = bounds.width < 620
        if narrow_header:
            root.add_label_to(content, FRACTAL_TITLE_ID, "Line Fractal Explorer", 34)
            var heading = default_label_style()
            heading.font_size = 22 if bounds.width >= 540 else 17
            root.set_style(FRACTAL_TITLE_ID, heading)
            root.add_label_to(content, FRACTAL_STATUS_SEGMENTS_ID, status_text, 0)
            root.set_wrap_text(FRACTAL_STATUS_SEGMENTS_ID)
            root.set_preferred_width(FRACTAL_STATUS_SEGMENTS_ID, panel_width)
            root.set_intrinsic_height(FRACTAL_STATUS_SEGMENTS_ID)
            root.set_min_height(FRACTAL_STATUS_SEGMENTS_ID, 20.0)
        else:
            var header = root.add_row_to(content, FRACTAL_STATUS_ID, 0, 34, 0, 8)
            root.add_label_to(header, FRACTAL_TITLE_ID, "Line Fractal Explorer", 34)
            var heading = default_label_style()
            heading.font_size = 22 if bounds.width >= 540 else 17
            root.set_style(FRACTAL_TITLE_ID, heading)
            root.add_label_to(header, FRACTAL_STATUS_SEGMENTS_ID, status_text, 30)
            root.set_container_alignment(header, JUSTIFY_START, ALIGN_CENTER)
        root.set_accessibility_label(FRACTAL_STATUS_SEGMENTS_ID, "Render status")
        root.set_accessibility_value(FRACTAL_STATUS_SEGMENTS_ID, status_text)

        var controls = root.add_row_to(content, FRACTAL_CONTROL_ROW_ID, 0, 36, 0, 6)
        root.add_button_to(controls, FRACTAL_PRESETS_ID, String("Presets · ", fractal_preset_name(self.preset_id), " ▴" if self.presets_open else " ▾"), 34)
        root.set_fixed_width(FRACTAL_PRESETS_ID, 228)
        root.add_button_to(controls, FRACTAL_OPTIONS_ID, "Options", 34)
        root.set_fixed_width(FRACTAL_OPTIONS_ID, 90)
        root.set_expanded(FRACTAL_PRESETS_ID, self.presets_open)
        root.set_expanded(FRACTAL_OPTIONS_ID, self.options_open)
        root.set_selected(FRACTAL_PRESETS_ID, self.presets_open)
        root.set_selected(FRACTAL_OPTIONS_ID, self.options_open)
        root.set_container_alignment(controls, JUSTIFY_START, ALIGN_CENTER)
        if bounds.width < 620:
            controls = root.add_row_to(content, FRACTAL_NARROW_DEPTH_ROW_ID, 0, 36, 0, 6)
            root.set_container_alignment(controls, JUSTIFY_START, ALIGN_CENTER)
        root.add_label_to(controls, FRACTAL_DEPTH_LABEL_ID, "Depth", 30)
        root.set_fixed_width(FRACTAL_DEPTH_LABEL_ID, 52)
        root.add_button_to(controls, FRACTAL_DEPTH_DOWN_ID, "-", 34)
        root.set_fixed_width(FRACTAL_DEPTH_DOWN_ID, 36)
        var input = TextInputControl(
            FRACTAL_DEPTH_INPUT_ID,
            self.depth_input.text,
            self.depth_input.cursor,
            self.depth_input.anchor,
            36.0,
        )
        input.set_composition(
            self.depth_input.composition,
            self.depth_input.composition_selection_start,
            self.depth_input.composition_selection_end,
        )
        root.add_to(controls, input.node())
        root.set_fixed_width(FRACTAL_DEPTH_INPUT_ID, 80.0)
        root.set_accessibility_label(FRACTAL_DEPTH_INPUT_ID, "Depth")
        root.add_button_to(controls, FRACTAL_DEPTH_UP_ID, "+", 34.0)
        root.set_fixed_width(FRACTAL_DEPTH_UP_ID, 36)

        if self.presets_open:
            var families = root.add_row_to(content, FRACTAL_GROUP_ROW_ID, 0, 32, 0, 6)
            var classic = self.picker_group == FRACTAL_GROUP_CLASSIC
            root.add_button_to(families, FRACTAL_CLASSIC_LABEL_ID, "✓ Classic" if classic else "Classic", 32)
            root.add_button_to(families, FRACTAL_EXPERIMENT_LABEL_ID, "Experimental" if classic else "✓ Experimental", 32)
            root.set_accessibility_label(FRACTAL_CLASSIC_LABEL_ID, "Classic")
            root.set_accessibility_label(FRACTAL_EXPERIMENT_LABEL_ID, "Experimental")
            root.set_fixed_width(FRACTAL_CLASSIC_LABEL_ID, 96)
            root.set_fixed_width(FRACTAL_EXPERIMENT_LABEL_ID, 134)
            root.set_container_alignment(families, JUSTIFY_START, ALIGN_CENTER)
            root.set_selected(FRACTAL_CLASSIC_LABEL_ID, self.picker_group == FRACTAL_GROUP_CLASSIC)
            root.set_selected(FRACTAL_EXPERIMENT_LABEL_ID, self.picker_group == FRACTAL_GROUP_EXPERIMENT)
            var grid = FRACTAL_CLASSIC_GRID_ID if self.picker_group == FRACTAL_GROUP_CLASSIC else FRACTAL_EXPERIMENT_GRID_ID
            self.build_preset_grid(root, content, grid, self.picker_group, 2 if bounds.width < 620 else FRACTAL_PRESET_GRID_COLUMNS)
        if self.options_open:
            var options = root.add_row_to(content, FRACTAL_OPTIONS_ROW_ID, 0, 36, 0, 6)
            root.add_checkbox_to(options, FRACTAL_GUIDES_ID, "Show guides", self.show_guides, 32)
            root.add_checkbox_to(options, FRACTAL_RANDOM_ID, "Random colors", self.random_colors, 32)
            root.add_button_to(options, FRACTAL_RESET_ID, "Reset preset", 34)
            root.set_accessibility_label(FRACTAL_RESET_ID, "Reset current preset")
            root.set_container_alignment(options, JUSTIFY_START, ALIGN_CENTER)
        var phone_preview = not self.fixed_artboard and bounds.width < FRACTAL_CANVAS_WIDTH - 0.5
        var canvas_width = panel_width if phone_preview else FRACTAL_CANVAS_WIDTH
        var canvas_height = FRACTAL_CANVAS_HEIGHT
        if phone_preview:
            var header_chrome: Float32 = 58.0 if narrow_header else 34.0
            var chrome: Float32 = header_chrome + 36.0 + 36.0 + 6.0 * 4.0 + 12.0
            var help_reserve: Float32 = 98.0
            var available = Float32(bounds.height) - chrome - help_reserve
            if available < 252.0:
                available = 252.0
            canvas_height = available
        root.add_canvas_to(
            content,
            FRACTAL_CANVAS_ID,
            "Interactive line fractal editor",
            canvas_height,
        )
        root.set_fixed_width(FRACTAL_CANVAS_ID, canvas_width)
        root.set_accessibility_label(
            FRACTAL_CANVAS_ID,
            "Interactive line fractal editor with draggable generator points and baseline",
        )
        root.set_accessibility_hint(
            FRACTAL_CANVAS_ID,
            "Drag red handles or scaffold points to shape the generator; drag blue handles or the baseline to reposition it",
        )
        root.add_label_to(
            content,
            FRACTAL_HELP_ID,
            "Drag red handles or the red scaffold to shape the generator. Drag blue handles or the blue line to reposition the baseline. Double-click a docked endpoint to reveal its inner generator handle.",
            0.0,
        )
        root.set_wrap_text(FRACTAL_HELP_ID)
        root.set_preferred_width(FRACTAL_HELP_ID, panel_width)
        root.set_intrinsic_height(FRACTAL_HELP_ID)
        root.layout()
        return root^

    def build_preset_grid(
        self,
        mut root: ColumnView,
        parent_id: Int,
        grid_id: Int,
        group: Int,
        columns: Int,
    ):
        var count = FRACTAL_CLASSIC_COUNT if group == FRACTAL_GROUP_CLASSIC else FRACTAL_PRESET_COUNT - FRACTAL_CLASSIC_COUNT
        var rows = (count + columns - 1) // columns
        _ = root.add_grid_to(
            parent_id,
            grid_id,
            Float32(rows * 42 - 8),
            columns,
            0.0,
            8.0,
        )
        for index in range(FRACTAL_PRESET_COUNT):
            if fractal_preset_group(index) != group:
                continue
            var label = fractal_preset_name(index)
            var active = index == self.preset_id
            if active:
                label = String("✓ ", label)
            var style = default_button_style()
            style.fill = default_panel_style().fill
            style.text = Color(0.70, 0.84, 1.0, 1.0)
            if active:
                style.fill = Color(0.10, 0.34, 0.62, 1.0)
                style.border = Color(0.35, 0.74, 1.0, 1.0)
                style.border_width = 1.0
            var button = ButtonControl(
                FRACTAL_PRESET_BUTTON_BASE + index,
                label,
                34.0,
                style,
                not active,
            )
            root.add_to(grid_id, button.node())
            root.set_accessibility_label(
                FRACTAL_PRESET_BUTTON_BASE + index,
                fractal_preset_name(index),
            )
            root.set_accessibility_value(
                FRACTAL_PRESET_BUTTON_BASE + index,
                String("Preset ", index + 1),
            )

    def update(mut self, event: Event, view: ColumnView) -> Bool:
        if event.kind == FRAME_TICK_KIND:
            self.last_click_age += event.delta_seconds
            if self.last_click_age > FRACTAL_DOUBLE_CLICK_SECONDS:
                self.last_click_endpoint = -1
            return False

        if event.target == FRACTAL_DEPTH_INPUT_ID:
            if event.kind == COMPOSITION_UPDATE_KIND:
                self.depth_input.set_composition(
                    event.text,
                    event.selection_start,
                    event.selection_end,
                )
                return True
            if event.kind == COMPOSITION_END_KIND:
                if not self.depth_input.has_composition():
                    return False
                self.depth_input.clear_composition()
                return True
            if event.kind == TEXT_INPUT_KIND:
                var changed: Bool
                if event.replacement_start >= 0 and event.replacement_end >= 0:
                    changed = self.depth_input.replace_text_range(
                        event.text,
                        event.replacement_start,
                        event.replacement_end,
                    )
                else:
                    changed = self.depth_input.insert_text(event.text)
                return self._apply_depth_edit(changed)
            if event.kind == KEY_DOWN_KIND:
                if event.key == KEY_ENTER:
                    var parsed = Natural()
                    if parsed.parse(self.depth_input.text):
                        return self.set_depth(parsed)
                    self.depth_input.set_text(self.depth.text())
                    return True
                var previous = self.depth_input.text
                var handled = self.depth_input.handle_key(event.key, event.modifiers)
                if previous != self.depth_input.text:
                    return self._apply_depth_edit(True)
                return handled
            return False

        if event.target == FRACTAL_PRESETS_ID and event.is_activation():
            self.presets_open = not self.presets_open
            self.options_open = False
            self.picker_group = fractal_preset_group(self.preset_id)
            return True
        if event.target == FRACTAL_OPTIONS_ID and event.is_activation():
            self.options_open = not self.options_open
            self.presets_open = False
            return True
        if event.is_activation() and (event.target == FRACTAL_CLASSIC_LABEL_ID or event.target == FRACTAL_EXPERIMENT_LABEL_ID):
            self.picker_group = FRACTAL_GROUP_CLASSIC if event.target == FRACTAL_CLASSIC_LABEL_ID else FRACTAL_GROUP_EXPERIMENT
            return True
        if event.target == FRACTAL_DEPTH_DOWN_ID and event.is_activation():
            var next = self.depth
            next.decrement()
            return self.set_depth(next)
        if event.target == FRACTAL_DEPTH_UP_ID and event.is_activation():
            var next = self.depth
            next.increment()
            return self.set_depth(next)
        if event.target == FRACTAL_RESET_ID and event.is_activation():
            self.reset_current_preset()
            return True
        if event.target == FRACTAL_GUIDES_ID and event.is_activation():
            self.show_guides = not self.show_guides
            return True
        if event.target == FRACTAL_RANDOM_ID and event.is_activation():
            self.random_colors = not self.random_colors
            self.reset_render_progress()
            return True

        if (
            event.target >= FRACTAL_PRESET_BUTTON_BASE
            and event.target < FRACTAL_PRESET_BUTTON_BASE + FRACTAL_PRESET_COUNT
            and event.is_activation()
        ):
            var next_preset = event.target - FRACTAL_PRESET_BUTTON_BASE
            if next_preset == self.preset_id:
                return False
            self.presets_open = False
            self.preset_id = next_preset
            self.geometry = fractal_preset_geometry(next_preset)
            self.endpoint0_revealed = False
            self.endpoint1_revealed = False
            self.reset_render_progress()
            return True

        if event.target == FRACTAL_CANVAS_ID:
            return self.update_canvas(event, view)
        return False

    @staticmethod
    def _drawing_origin(canvas: Rect, fixed_artboard: Bool = False) -> Point:
        # A wide host crops the fixed-resolution artboard horizontally. Keep the
        # preset center in view without shifting the phone preview well.
        if fixed_artboard or canvas.width > FRACTAL_CANVAS_WIDTH + 0.5:
            return Point(canvas.x + min(Float32(0), canvas.width / 2 - FRACTAL_PRESET_TARGET_CENTER_X), canvas.y)
        return Point(canvas.x, canvas.y)

    @staticmethod
    def _preview_well_rect(canvas_bounds: Rect, origin: Point, fixed_artboard: Bool = False) -> Rect:
        if fixed_artboard or canvas_bounds.width > FRACTAL_CANVAS_WIDTH + 0.5:
            return Rect(
                origin.x + FRACTAL_PREVIEW_X,
                origin.y + FRACTAL_PREVIEW_Y,
                FRACTAL_PREVIEW_WIDTH,
                FRACTAL_PREVIEW_HEIGHT,
            )
        var margin_x = FRACTAL_BASELINE_RADIUS + 14.0
        # Extra top inset leaves room above the default Koch peak when the user
        # drags upward on phone; desktop keeps this space via FRACTAL_PREVIEW_Y.
        var margin_y_top = FRACTAL_BASELINE_RADIUS + 10.0 + FRACTAL_PREVIEW_Y
        var margin_y_bottom = FRACTAL_BASELINE_RADIUS + 10.0
        return Rect(
            origin.x + margin_x,
            origin.y + margin_y_top,
            max(canvas_bounds.width - margin_x * 2.0, 0.0),
            max(canvas_bounds.height - margin_y_top - margin_y_bottom, 0.0),
        )

    @staticmethod
    def _bitmap_dest_rect(canvas_bounds: Rect, origin: Point, fixed_artboard: Bool = False) -> Rect:
        if fixed_artboard or canvas_bounds.width > FRACTAL_CANVAS_WIDTH + 0.5:
            return Rect(origin.x, origin.y, FRACTAL_CANVAS_WIDTH, FRACTAL_CANVAS_HEIGHT)
        return Self._preview_well_rect(canvas_bounds, origin, fixed_artboard)

    @staticmethod
    def _overlay_point(canvas_bounds: Rect, origin: Point, point: Point, fixed_artboard: Bool = False) -> Point:
        if fixed_artboard or canvas_bounds.width > FRACTAL_CANVAS_WIDTH + 0.5:
            return Point(origin.x + point.x, origin.y + point.y)
        var dest = Self._bitmap_dest_rect(canvas_bounds, origin, fixed_artboard)
        return Point(
            dest.x + point.x * dest.width / FRACTAL_CANVAS_WIDTH,
            dest.y + point.y * dest.height / FRACTAL_CANVAS_HEIGHT,
        )

    @staticmethod
    def _artboard_point(canvas_bounds: Rect, local: Point, fixed_artboard: Bool = False) -> Point:
        """Invert preview-well scaling into fixed artboard coordinates."""
        if fixed_artboard or canvas_bounds.width > FRACTAL_CANVAS_WIDTH + 0.5:
            return local
        var origin = Self._drawing_origin(canvas_bounds, fixed_artboard)
        var dest = Self._bitmap_dest_rect(canvas_bounds, origin, fixed_artboard)
        return Point(
            (local.x - (dest.x - origin.x)) * FRACTAL_CANVAS_WIDTH / dest.width,
            (local.y - (dest.y - origin.y)) * FRACTAL_CANVAS_HEIGHT / dest.height,
        )

    def update_canvas(mut self, event: Event, view: ColumnView) -> Bool:
        var canvas_bounds = view.bounds_for(FRACTAL_CANVAS_ID)
        var origin = Self._drawing_origin(canvas_bounds, self.fixed_artboard)
        var local = Point(event.position.x - origin.x, event.position.y - origin.y)
        return self.update_canvas_point(
            event,
            Self._artboard_point(canvas_bounds, local, self.fixed_artboard),
        )

    def update_canvas_point(mut self, event: Event, local: Point) -> Bool:
        """Handle a pointer already mapped into fractal artboard coordinates."""
        if event.kind == POINTER_DOWN_KIND:
            var baseline_index = self.baseline_hit(local)
            if baseline_index >= 0:
                var same_endpoint = baseline_index == self.last_click_endpoint
                if (
                    same_endpoint
                    and self.last_click_age <= FRACTAL_DOUBLE_CLICK_SECONDS
                    and _distance(local, self.last_click_position) <= FRACTAL_HIT_RADIUS
                    and (
                        (baseline_index == 0 and self.geometry.endpoint0_docked)
                        or (baseline_index == 1 and self.geometry.endpoint1_docked)
                    )
                ):
                    if baseline_index == 0:
                        self.endpoint0_revealed = not self.endpoint0_revealed
                    else:
                        self.endpoint1_revealed = not self.endpoint1_revealed
                    self.last_click_endpoint = -1
                    return True
                self.last_click_endpoint = baseline_index
                self.last_click_position = local
                self.last_click_age = 0.0
            else:
                self.last_click_endpoint = -1
            var target = self.hit_test(local)
            if target != FRACTAL_TARGET_NONE:
                self.drag_target = target
                self.drag_anchor = local
                self.drag_position = local
                self.drag_start_geometry = self.geometry.clone()
                self.dragging = True
                return True
            return False

        if event.kind == POINTER_MOVE_KIND or event.kind == DRAG_UPDATE_KIND:
            if not self.dragging:
                return False
            # Native routing may deliver both pointer-move and drag-update for
            # one position. Preserve render progress on the duplicate event.
            if local.x == self.drag_position.x and local.y == self.drag_position.y:
                return False
            self.drag_position = local
            self.last_click_endpoint = -1
            var delta = Point(
                local.x - self.drag_anchor.x,
                local.y - self.drag_anchor.y,
            )
            self.geometry = _apply_drag(self.drag_start_geometry, self.drag_target, delta)
            self.reset_render_progress()
            return True

        if event.kind == DRAG_BEGIN_KIND:
            return self.dragging

        if (
            event.kind == POINTER_UP_KIND
            or event.kind == DROP_KIND
            or event.kind == POINTER_CANCEL_KIND
            or event.kind == CLICK_KIND
        ):
            var changed = self.dragging
            self.drag_target = FRACTAL_TARGET_NONE
            self.dragging = False
            return changed
        return False

    def baseline_hit(self, point: Point) -> Int:
        if _distance(point, self.geometry.baseline_start) <= FRACTAL_HIT_RADIUS:
            return 0
        if _distance(point, self.geometry.baseline_end) <= FRACTAL_HIT_RADIUS:
            return 1
        return -1

    def hit_test(self, point: Point) -> Int:
        if self.geometry.endpoint0_docked and self.endpoint0_revealed:
            if _distance(point, self.geometry.generator_points[0]) <= FRACTAL_NESTED_ENDPOINT_RADIUS + FRACTAL_NESTED_HIT_TOLERANCE:
                return FRACTAL_TARGET_ENDPOINT_BASE
        if self.geometry.endpoint1_docked and self.endpoint1_revealed:
            var last = len(self.geometry.generator_points) - 1
            if _distance(point, self.geometry.generator_points[last]) <= FRACTAL_NESTED_ENDPOINT_RADIUS + FRACTAL_NESTED_HIT_TOLERANCE:
                return FRACTAL_TARGET_ENDPOINT_BASE + 1

        var base0_distance = _distance(point, self.geometry.baseline_start)
        if base0_distance <= FRACTAL_BASELINE_RADIUS:
            var nested_claims = self.geometry.endpoint0_docked and self.endpoint0_revealed
            if not nested_claims or base0_distance > FRACTAL_NESTED_ENDPOINT_RADIUS + FRACTAL_NESTED_HIT_TOLERANCE - 1.0:
                return FRACTAL_TARGET_BASELINE_POINT_BASE
        var base1_distance = _distance(point, self.geometry.baseline_end)
        if base1_distance <= FRACTAL_BASELINE_RADIUS:
            var nested_claims = self.geometry.endpoint1_docked and self.endpoint1_revealed
            if not nested_claims or base1_distance > FRACTAL_NESTED_ENDPOINT_RADIUS + FRACTAL_NESTED_HIT_TOLERANCE - 1.0:
                return FRACTAL_TARGET_BASELINE_POINT_BASE + 1

        for index in range(len(self.geometry.generator_points)):
            var endpoint_hidden = (
                (index == 0 and self.geometry.endpoint0_docked and not self.endpoint0_revealed)
                or (
                    index == len(self.geometry.generator_points) - 1
                    and self.geometry.endpoint1_docked
                    and not self.endpoint1_revealed
                )
            )
            if endpoint_hidden:
                continue
            if _distance(point, self.geometry.generator_points[index]) <= FRACTAL_HIT_RADIUS:
                return FRACTAL_TARGET_GENERATOR_BASE + index

        for index in range(len(self.geometry.generator_points) - 1):
            if _point_to_segment_distance(
                point,
                self.geometry.generator_points[index],
                self.geometry.generator_points[index + 1],
            ) <= FRACTAL_HIT_RADIUS:
                return FRACTAL_TARGET_GENERATOR_SHAPE
        if _point_to_segment_distance(
            point,
            self.geometry.baseline_start,
            self.geometry.baseline_end,
        ) <= FRACTAL_HIT_RADIUS:
            return FRACTAL_TARGET_BASELINE
        return FRACTAL_TARGET_NONE

    def _apply_depth_edit(mut self, changed: Bool) -> Bool:
        # Keep an invalid draft editable until Enter restores the last valid depth.
        if changed:
            var parsed = Natural()
            if parsed.parse(self.depth_input.text) and not (parsed == self.depth):
                self.depth = parsed
                self.reset_render_progress()
        return changed

    def set_depth(mut self, value: Int) -> Bool:
        return self.set_depth(Natural(value))

    def set_depth(mut self, value: Natural) -> Bool:
        var depth_changed = not (value == self.depth)
        var input_changed = self.depth_input.text != value.text()
        self.depth = value
        self.depth_input.set_text(value.text())
        if depth_changed:
            self.reset_render_progress()
        return depth_changed or input_changed

    def reset_current_preset(mut self):
        self.geometry = fractal_preset_geometry(self.preset_id)
        self.endpoint0_revealed = False
        self.endpoint1_revealed = False
        self.reset_render_progress()

    def reset_render_progress(mut self):
        """Restart an unrestricted job, retaining only a cheap complete preview."""
        self.local_segments = _local_segments(self.geometry)
        var preview_depth = 0
        var leaves = 1
        var branches = len(self.local_segments)
        while preview_depth < self.depth.bounded_value(FRACTAL_RENDER_BATCH) and branches > 0:
            var next_leaves = leaves * branches
            if next_leaves * (preview_depth + 2) > FRACTAL_RENDER_BATCH:
                break
            leaves = next_leaves
            preview_depth += 1
        self.rendered_segments = List[FractalSegment]()
        var preview = FractalCursor(Natural(preview_depth), self.geometry.baseline_start, self.geometry.baseline_end)
        # Replaying complete leaf addresses costs more than a DFS tree. This
        # bound is still independent of the requested depth and output size.
        while not preview.finished:
            if preview.step(self.local_segments, self.geometry.baseline_start, self.geometry.baseline_end):
                self.rendered_segments.append(preview.leaf)
        self.cursor = FractalCursor(self.depth, self.geometry.baseline_start, self.geometry.baseline_end)
        self.raster.reset(Int(FRACTAL_CANVAS_WIDTH), Int(FRACTAL_CANVAS_HEIGHT))
        self.raster.fill_solid(
            Color(246.0 / 255.0, 242.0 / 255.0, 233.0 / 255.0, 1.0),
        )
        self.coordinate_overflow = False

    def advance_render(mut self, budget: Int = FRACTAL_RENDER_BATCH) -> Bool:
        """Yield after a bounded number of transforms, even before first output.

        Each branch stops at the requested depth or below one raster pixel.
        The canvas consumes each leaf immediately.
        """
        if self.cursor.finished:
            return False
        var changed = False
        for _ in range(max(budget, 1)):
            if self.cursor.finished:
                break
            if self.cursor.step(self.local_segments, self.geometry.baseline_start, self.geometry.baseline_end):
                var segment = self.cursor.leaf
                var color = Color(28.0 / 255.0, 96.0 / 255.0, 99.0 / 255.0, 1.0)
                if self.random_colors:
                    color = _random_line_color(segment.start, segment.end)
                if not self.raster.stroke_line(segment.start, segment.end, color):
                    self.coordinate_overflow = True
                changed = True
        return changed

    def render_complete(self) -> Bool:
        return self.cursor.finished

    def advance_frame(mut self, nanoseconds: Int = 4_000_000) -> Bool:
        """Use the frame's time allowance instead of throttling leaf count."""
        if self.cursor.finished:
            return False
        var started = perf_counter_ns()
        var changed = False
        while True:
            changed = self.advance_render(64) or changed
            if self.cursor.finished or perf_counter_ns() - started >= max(nanoseconds, 0):
                break
        return changed

    def rendered_segment_count(self) -> Int:
        """Machine-sized metric only; the job's exact counter never saturates."""
        if self.cursor.emitted.is_zero():
            return len(self.rendered_segments)
        return self.cursor.emitted.bounded_value(Int.MAX)

    def pending_job_count(self) -> Int:
        """The replay engine retains at most one active geometry job."""
        return 0 if self.cursor.finished else 1

    def branch_factor(self) -> Int:
        var result = len(self.geometry.generator_points) - 1
        return result if result > 1 else 1

    def estimated_segments_label(self) -> String:
        var status = "Complete" if self.render_complete() else "Rendering"
        var result = String(status, " · rendered ", self.cursor.emitted.text())
        if self.coordinate_overflow:
            result += " · float overflow"
        return result

    def build_scene(self, canvas_bounds: Rect) -> Scene:
        """Build a backend-neutral snapshot of the current fractal canvas."""
        var scene = Scene()
        var canvas_fill = Color(246.0 / 255.0, 242.0 / 255.0, 233.0 / 255.0, 1.0)
        var preview_fill = Color(1.0, 1.0, 1.0, 0.92)
        var border = Color(204.0 / 255.0, 188.0 / 255.0, 160.0 / 255.0, 1.0)
        scene.append_rect(FRACTAL_CANVAS_ID, canvas_bounds, canvas_fill)
        var origin = Self._drawing_origin(canvas_bounds, self.fixed_artboard)
        var preview = Self._preview_well_rect(canvas_bounds, origin, self.fixed_artboard)
        scene.append_rect(FRACTAL_CANVAS_ID + 1, preview, preview_fill)
        scene.append_line(
            FRACTAL_CANVAS_ID + 2,
            Point(preview.x, preview.y),
            Point(preview.x + preview.width, preview.y),
            border,
            1.0,
        )
        scene.append_line(
            FRACTAL_CANVAS_ID + 3,
            Point(preview.x + preview.width, preview.y),
            Point(preview.x + preview.width, preview.y + preview.height),
            border,
            1.0,
        )
        scene.append_line(
            FRACTAL_CANVAS_ID + 4,
            Point(preview.x + preview.width, preview.y + preview.height),
            Point(preview.x, preview.y + preview.height),
            border,
            1.0,
        )
        scene.append_line(
            FRACTAL_CANVAS_ID + 5,
            Point(preview.x, preview.y + preview.height),
            Point(preview.x, preview.y),
            border,
            1.0,
        )
        for index in range(0 if self.render_complete() else len(self.rendered_segments)):
            var segment = self.rendered_segments[index]
            var color = Color(28.0 / 255.0, 96.0 / 255.0, 99.0 / 255.0, 1.0)
            if self.random_colors:
                color = _random_line_color(segment.start, segment.end)
            scene.append_line(
                FRACTAL_CANVAS_ID + 100 + index,
                Self._overlay_point(canvas_bounds, origin, segment.start, self.fixed_artboard),
                Self._overlay_point(canvas_bounds, origin, segment.end, self.fixed_artboard),
                color,
                1.0,
            )
        if not self.cursor.emitted.is_zero():
            scene.append_bitmap(
                FRACTAL_CANVAS_ID + 6,
                Self._bitmap_dest_rect(canvas_bounds, origin, self.fixed_artboard),
                self.raster,
            )
        scene.append_line(
            FRACTAL_CANVAS_ID + 2,
            Self._overlay_point(canvas_bounds, origin, self.geometry.baseline_start, self.fixed_artboard),
            Self._overlay_point(canvas_bounds, origin, self.geometry.baseline_end, self.fixed_artboard),
            Color(55.0 / 255.0, 108.0 / 255.0, 171.0 / 255.0, 1.0),
            3.0,
        )
        if self.show_guides:
            for index in range(len(self.geometry.generator_points) - 1):
                scene.append_line(
                    FRACTAL_CANVAS_ID + 10000 + index,
                    Self._overlay_point(canvas_bounds, origin, self.geometry.generator_points[index], self.fixed_artboard),
                    Self._overlay_point(canvas_bounds, origin, self.geometry.generator_points[index + 1], self.fixed_artboard),
                    Color(186.0 / 255.0, 57.0 / 255.0, 39.0 / 255.0, 1.0),
                    2.0,
                )

            # The browser hosts this component through the scene contract,
            # while the standalone example uses the richer canvas painter.
            # Keep the editable scaffold and endpoint affordances in the
            # shared scene so both hosts expose the same interaction model.
            var handle_base = FRACTAL_CANVAS_ID + 20000
            for index in range(len(self.geometry.generator_points)):
                var is_first = index == 0
                var is_last = index == len(self.geometry.generator_points) - 1
                var point = self.geometry.generator_points[index]
                var center = Self._overlay_point(canvas_bounds, origin, point, self.fixed_artboard)
                if is_first and self.geometry.endpoint0_docked:
                    _append_scene_docked_endpoint(
                        scene,
                        handle_base + index * 4,
                        center,
                        self.endpoint0_revealed,
                    )
                elif is_last and self.geometry.endpoint1_docked:
                    _append_scene_docked_endpoint(
                        scene,
                        handle_base + index * 4,
                        center,
                        self.endpoint1_revealed,
                    )
                else:
                    _append_scene_circle(
                        scene,
                        handle_base + index * 4,
                        center,
                        FRACTAL_HANDLE_RADIUS,
                        Color(215.0 / 255.0, 83.0 / 255.0, 63.0 / 255.0, 1.0),
                    )

        var baseline_handle_base = FRACTAL_CANVAS_ID + 21000
        for index in range(2):
            var point = self.geometry.baseline_start if index == 0 else self.geometry.baseline_end
            var center = Self._overlay_point(canvas_bounds, origin, point, self.fixed_artboard)
            var docked = self.geometry.endpoint0_docked if index == 0 else self.geometry.endpoint1_docked
            var revealed = self.endpoint0_revealed if index == 0 else self.endpoint1_revealed
            if docked:
                _append_scene_docked_endpoint(
                    scene,
                    baseline_handle_base + index * 4,
                    center,
                    revealed,
                )
            else:
                _append_scene_circle(
                    scene,
                    baseline_handle_base + index * 4,
                    center,
                    FRACTAL_BASELINE_RADIUS,
                    Color(87.0 / 255.0, 140.0 / 255.0, 201.0 / 255.0, 1.0),
                )
        return scene^

    def paint_canvas[Painter: FractalCanvasPainter](
        self,
        mut painter: Painter,
        canvas_bounds: Rect,
        clip_bounds: Rect,
    ) raises:
        """Paint the live snapshot into a host canvas."""
        painter.set_canvas_bounds(canvas_bounds)
        var clip = canvas_bounds.intersection(clip_bounds)
        painter.begin(clip)
        if clip.width <= 0.0 or clip.height <= 0.0:
            painter.end()
            return
        painter.fill_rect(
            canvas_bounds,
            Color(246.0 / 255.0, 242.0 / 255.0, 233.0 / 255.0, 1.0),
            Color(0.0, 0.0, 0.0, 0.0),
            0.0,
        )
        var origin = Self._drawing_origin(canvas_bounds, self.fixed_artboard)
        var preview = Self._preview_well_rect(canvas_bounds, origin, self.fixed_artboard)
        painter.fill_rect(
            preview,
            Color(1.0, 1.0, 1.0, 0.92),
            Color(204.0 / 255.0, 188.0 / 255.0, 160.0 / 255.0, 1.0),
            1.0,
        )
        painter.begin_line_geometry()
        var color = Color(28.0 / 255.0, 96.0 / 255.0, 99.0 / 255.0, 1.0)
        if not self.render_complete() and not self.random_colors:
            for index in range(len(self.rendered_segments)):
                var segment = self.rendered_segments[index]
                painter.line(
                    Self._overlay_point(canvas_bounds, origin, segment.start, self.fixed_artboard),
                    Self._overlay_point(canvas_bounds, origin, segment.end, self.fixed_artboard),
                    color,
                    1.0,
                )
        elif not self.render_complete():
            for index in range(len(self.rendered_segments)):
                var segment = self.rendered_segments[index]
                painter.line(
                    Self._overlay_point(canvas_bounds, origin, segment.start, self.fixed_artboard),
                    Self._overlay_point(canvas_bounds, origin, segment.end, self.fixed_artboard),
                    _random_line_color(segment.start, segment.end),
                    1.0,
                )
        if not self.cursor.emitted.is_zero():
            painter.bitmap(
                self.raster,
                Self._bitmap_dest_rect(canvas_bounds, origin, self.fixed_artboard),
            )
        painter.end_line_geometry()

        var baseline_start = Self._overlay_point(canvas_bounds, origin, self.geometry.baseline_start, self.fixed_artboard)
        var baseline_end = Self._overlay_point(canvas_bounds, origin, self.geometry.baseline_end, self.fixed_artboard)
        painter.line(
            baseline_start,
            baseline_end,
            Color(55.0 / 255.0, 108.0 / 255.0, 171.0 / 255.0, 1.0),
            3.0,
        )
        if self.show_guides:
            for index in range(len(self.geometry.generator_points) - 1):
                var start = self.geometry.generator_points[index]
                var end = self.geometry.generator_points[index + 1]
                painter.line(
                    Self._overlay_point(canvas_bounds, origin, start, self.fixed_artboard),
                    Self._overlay_point(canvas_bounds, origin, end, self.fixed_artboard),
                    Color(186.0 / 255.0, 57.0 / 255.0, 39.0 / 255.0, 1.0),
                    2.0,
                )
            for index in range(len(self.geometry.generator_points)):
                var is_first = index == 0
                var is_last = index == len(self.geometry.generator_points) - 1
                var point = self.geometry.generator_points[index]
                var center = Self._overlay_point(canvas_bounds, origin, point, self.fixed_artboard)
                if is_first and self.geometry.endpoint0_docked:
                    self.paint_docked_endpoint(painter, center, self.endpoint0_revealed)
                elif is_last and self.geometry.endpoint1_docked:
                    self.paint_docked_endpoint(painter, center, self.endpoint1_revealed)
                else:
                    painter.circle(
                        center,
                        FRACTAL_HANDLE_RADIUS,
                        Color(215.0 / 255.0, 83.0 / 255.0, 63.0 / 255.0, 1.0),
                        Color(0.0, 0.0, 0.0, 0.0),
                        0.0,
                    )
        for index in range(2):
            var center = baseline_start if index == 0 else baseline_end
            var docked = self.geometry.endpoint0_docked if index == 0 else self.geometry.endpoint1_docked
            var revealed = self.endpoint0_revealed if index == 0 else self.endpoint1_revealed
            if docked:
                self.paint_docked_endpoint(painter, center, revealed)
            else:
                painter.circle(
                    center,
                    FRACTAL_BASELINE_RADIUS,
                    Color(87.0 / 255.0, 140.0 / 255.0, 201.0 / 255.0, 1.0),
                    Color(0.0, 0.0, 0.0, 0.0),
                    0.0,
                )
        painter.end()

    def paint_docked_endpoint[Painter: FractalCanvasPainter](
        self,
        mut painter: Painter,
        center: Point,
        red_active: Bool,
    ) raises:
        var outer = Color(87.0 / 255.0, 140.0 / 255.0, 201.0 / 255.0, 1.0)
        var inner = Color(184.0 / 255.0, 49.0 / 255.0, 90.0 / 255.0, 1.0)
        var ring = Color(230.0 / 255.0, 238.0 / 255.0, 250.0 / 255.0, 1.0)
        if not red_active:
            outer = Color(184.0 / 255.0, 49.0 / 255.0, 90.0 / 255.0, 1.0)
            inner = Color(87.0 / 255.0, 140.0 / 255.0, 201.0 / 255.0, 1.0)
            ring = Color(250.0 / 255.0, 227.0 / 255.0, 235.0 / 255.0, 1.0)
        painter.circle(
            center,
            FRACTAL_BASELINE_RADIUS,
            outer,
            ring,
            1.0,
        )
        painter.circle(
            center,
            FRACTAL_NESTED_ENDPOINT_RADIUS,
            inner,
            Color(0.0, 0.0, 0.0, 0.0),
            0.0,
        )

    def clipboard_copy(mut self, target: Int, view: ColumnView) -> String:
        if target == FRACTAL_DEPTH_INPUT_ID:
            return self.depth_input.selected_text()
        return ""

    def clipboard_cut(mut self, target: Int, view: ColumnView) -> String:
        if target == FRACTAL_DEPTH_INPUT_ID:
            var changed = self.depth_input.cut_selection()
            if self._apply_depth_edit(changed):
                return self.depth_input.clipboard
        return ""

    def clipboard_paste(mut self, target: Int, text: String, view: ColumnView) -> Bool:
        if target == FRACTAL_DEPTH_INPUT_ID:
            var changed = self.depth_input.insert_text(text)
            return self._apply_depth_edit(changed)
        return False
