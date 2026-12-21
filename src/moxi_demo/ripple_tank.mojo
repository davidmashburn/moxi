"""Wave simulation and reflected circle geometry for the water-table demo."""
from moxi.geometry import Point, Rect
from moxi.palette import Color
from moxi.scene import LineSink
from moxi.canvas import Canvas
from std.math import floor


comptime RIPPLE_CAPACITY = 32
comptime RIPPLE_LIFETIME = Float32(1.6)
comptime RIPPLE_SPEED = Float32(246.0)
comptime RIPPLE_FADE_IN_DISTANCE = Float32(28.0)
comptime HOLD_EMISSION_SECONDS = Float32(1.0 / 15.0)
comptime HOVER_EMISSION_SECONDS = Float32(0.30)


def image_center(tile: Int, length: Float32, offset: Float32) -> Float32:
    # Unfold successive wall reflections into alternating mirror images.
    var local = offset - Float32(tile) * length
    return local if tile % 2 == 0 else length - local


struct RippleTank(ImplicitlyCopyable):
    """Emit bounded ripple fronts from the real window pointer."""

    var ripple_cursor: Int
    var emission_elapsed: Float32
    var seeded: Bool
    var was_pointer_down: Bool
    var ripple_x: SIMD[DType.float32, RIPPLE_CAPACITY]
    var ripple_y: SIMD[DType.float32, RIPPLE_CAPACITY]
    var ripple_age: SIMD[DType.float32, RIPPLE_CAPACITY]
    var ripple_strength: SIMD[DType.float32, RIPPLE_CAPACITY]

    def __init__(out self):
        self.ripple_cursor = 0
        self.emission_elapsed = 0.0
        self.seeded = False
        self.was_pointer_down = False
        self.ripple_x = SIMD[DType.float32, RIPPLE_CAPACITY](0.0)
        self.ripple_y = SIMD[DType.float32, RIPPLE_CAPACITY](0.0)
        self.ripple_age = SIMD[DType.float32, RIPPLE_CAPACITY](0.0)
        self.ripple_strength = SIMD[DType.float32, RIPPLE_CAPACITY](0.0)

    def emit(
        mut self,
        point: Point,
        strength: Float32,
        initial_age: Float32 = 0.0,
    ):
        self.ripple_x[self.ripple_cursor] = point.x
        self.ripple_y[self.ripple_cursor] = point.y
        self.ripple_age[self.ripple_cursor] = initial_age
        self.ripple_strength[self.ripple_cursor] = strength
        self.ripple_cursor = (self.ripple_cursor + 1) % RIPPLE_CAPACITY

    def advance(
        mut self,
        bounds: Rect,
        pointer: Point,
        pointer_down: Bool,
        delta_seconds: Float32 = Float32(1.0 / 60.0),
    ):
        var delta = delta_seconds
        if delta < 0.0:
            delta = 0.0
        elif delta > 0.05:
            delta = 0.05
        self.emission_elapsed += delta
        for index in range(RIPPLE_CAPACITY):
            if self.ripple_strength[index] > 0.0:
                self.ripple_age[index] += delta
                if self.ripple_age[index] >= RIPPLE_LIFETIME:
                    self.ripple_strength[index] = 0.0

        var basin = self.basin(bounds)
        var pointer_inside = basin.contains(pointer)
        if not self.seeded:
            self.seeded = True
            if not pointer_inside or not pointer_down:
                self.emit(
                    Point(
                        basin.x + basin.width * 0.5,
                        basin.y + basin.height * 0.5,
                    ),
                    Float32(0.52),
                )
        if pointer_inside and pointer_down:
            if not self.was_pointer_down:
                self.emit(pointer, Float32(1.0), Float32(0.3))
                self.emission_elapsed = 0.0
            elif self.emission_elapsed >= HOLD_EMISSION_SECONDS:
                self.emission_elapsed -= HOLD_EMISSION_SECONDS
                self.emit(pointer, Float32(1.0), self.emission_elapsed)
        elif pointer_inside:
            if self.was_pointer_down:
                self.emission_elapsed = 0.0
            elif self.emission_elapsed >= HOVER_EMISSION_SECONDS:
                self.emission_elapsed -= HOVER_EMISSION_SECONDS
                self.emit(pointer, Float32(0.46), self.emission_elapsed)
        else:
            self.emission_elapsed = 0.0
        self.was_pointer_down = pointer_down

    def basin(self, bounds: Rect) -> Rect:
        return Rect(
            bounds.x + 24.0,
            bounds.y + 78.0,
            bounds.width - 48.0,
            bounds.height - 102.0,
        )

    def active(self) -> Bool:
        for i in range(RIPPLE_CAPACITY):
            if self.ripple_strength[i] > 0:
                return True
        return False

    def draw_grid[Sink: LineSink](self, mut scene: Sink, basin: Rect):
        for index in range(7):
            var x = basin.x + Float32(index + 1) * basin.width / Float32(8.0)
            scene.append_line(
                20 + index,
                Point(x, basin.y),
                Point(x, basin.y + basin.height),
                Color(0.18, 0.48, 0.52, 0.13),
                1.0,
            )
        for index in range(4):
            var y = basin.y + Float32(index + 1) * basin.height / Float32(5.0)
            scene.append_line(
                30 + index,
                Point(basin.x, y),
                Point(basin.x + basin.width, y),
                Color(0.18, 0.48, 0.52, 0.13),
                1.0,
            )

    def wave_stroke(self, ripple: Int) -> Tuple[Float32, Float32, Float32]:
        """Return radius, opacity and width for either renderer."""
        var strength = self.ripple_strength[ripple]
        var age = self.ripple_age[ripple]
        var radius = age * RIPPLE_SPEED
        var fade = min(Float32(1), max(Float32(0), (radius - 8) / RIPPLE_FADE_IN_DISTANCE))
        fade = fade * fade * (3 - 2 * fade)
        var life = 1 - age / RIPPLE_LIFETIME
        return radius, strength * fade * life * life * 0.95, 2 + strength * 0.35

    def draw_wave[C: Canvas](
        self, mut surface: C, basin: Rect, origin: Point,
        radius: Float32, color: Color, width: Float32,
    ):
        var x = origin.x - basin.x
        var y = origin.y - basin.y
        var reach = radius + width * 0.5
        # Visit the tiles the original wave reaches. Reflect its center back
        # into the tank's coordinate system and let the basin clip each arc.
        var first_row = Int(floor((y - reach) / basin.height))
        var last_row = Int(floor((y + reach) / basin.height))
        var first_col = Int(floor((x - reach) / basin.width))
        var last_col = Int(floor((x + reach) / basin.width))
        for row in range(first_row, last_row + 1):
            var cy = image_center(row, basin.height, y)
            for col in range(first_col, last_col + 1):
                var cx = image_center(col, basin.width, x)
                surface.stroke_circle(Point(basin.x + cx, basin.y + cy), radius, width, color)

    def draw_basin[C: Canvas](self, mut surface: C, basin: Rect):
        self.draw_grid(surface, basin)
        surface.push_clip(basin)
        if basin.width > 1 and basin.height > 1:
            for ripple in range(RIPPLE_CAPACITY):
                var radius, alpha, width = self.wave_stroke(ripple)
                if alpha > 0.01:
                    self.draw_wave(
                        surface, basin,
                        Point(self.ripple_x[ripple], self.ripple_y[ripple]),
                        radius, Color(0.42, 0.90, 1.0, alpha), width,
                    )
        surface.pop_clip()
        self.draw_border(surface, basin)

    def draw_border[Sink: LineSink](self, mut scene: Sink, basin: Rect):
        scene.append_line(
            15100,
            Point(basin.x, basin.y),
            Point(basin.x + basin.width, basin.y),
            Color(0.32, 0.72, 0.78, 0.75),
            2.0,
        )
        scene.append_line(
            15101,
            Point(basin.x + basin.width, basin.y),
            Point(basin.x + basin.width, basin.y + basin.height),
            Color(0.32, 0.72, 0.78, 0.75),
            2.0,
        )
        scene.append_line(
            15102,
            Point(basin.x + basin.width, basin.y + basin.height),
            Point(basin.x, basin.y + basin.height),
            Color(0.32, 0.72, 0.78, 0.75),
            2.0,
        )
        scene.append_line(
            15103,
            Point(basin.x, basin.y + basin.height),
            Point(basin.x, basin.y),
            Color(0.32, 0.72, 0.78, 0.75),
            2.0,
        )
