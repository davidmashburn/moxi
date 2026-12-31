"""Incremental preview of a copied path on the current pixel layer."""
from std.math import ceil
from moxi.pixel_brush import PixelBrush, MAX_DIAMETER
from moxi.pixel_tiles import PixelPlane, MAX_SIDE
from moxi.pixel_tone import OFF
from .airbrush import Airbrush
from .pixel_angle import NibSettings
from .pixel_guide import PixelGuide, GuideCursor
from .pixel_symmetry import PixelSymmetry, CONTINUOUS
from .symmetry import Mirror


# Actual brush work covers scanlines and candidate pixels across all tips.
# The per-sample guard still applies, and a sparse plane has its own byte cap.
comptime MAX_STROKE_WORK = 1 << 28
comptime _TARGET_WORK = 1 << 16


struct GuideStroke(Movable):
    """Own one cursor. Caller opens the plane transaction and decides whether to keep the preview."""
    var _cursor: GuideCursor
    var _brush: PixelBrush
    var _tips: Optional[PixelSymmetry]
    var _x: Float64
    var _y: Float64
    var _remaining: Int
    var _failed: Bool

    def __init__(out self, guide: PixelGuide, brush: PixelBrush, origin_x: Int = 0, origin_y: Int = 0,
                 mode: Mirror = Mirror.OFF, cx: Float64 = 0, cy: Float64 = 0, tilt: Int = 0,
                 spacing: Int = CONTINUOUS, air: Airbrush = Airbrush(), shape: NibSettings = NibSettings(),
                 budget: Int = MAX_STROKE_WORK) raises:
        if (not -MAX_SIDE <= origin_x <= MAX_SIDE or not -MAX_SIDE <= origin_y <= MAX_SIDE
                or not (brush.diameter > 0 and brush.diameter <= MAX_DIAMETER) or brush.cloning or brush.tone.kind != OFF
                or not air.valid() or not shape.valid() or not 0 < budget <= MAX_STROKE_WORK):
            raise Error("Invalid guide brush")
        self._x = Float64(origin_x)
        self._y = Float64(origin_y)
        self._brush = brush
        self._tips = None
        self._remaining = budget
        self._failed = False
        var span = 64
        if mode != Mirror.OFF or tilt or spacing or air.active() or shape.active():
            self._tips = PixelSymmetry(brush,mode,cx-self._x,cy-self._y,tilt,spacing,air=air,shape=shape)
            # Even at the minimum spacing of one pixel, yield frequently for wide or repeated tips.
            if spacing or air.active() or shape.active():
                var side = Int(ceil(brush.diameter))+4
                span = max(1,min(span,_TARGET_WORK//(side*side*mode.count())))
        self._cursor = GuideCursor(guide,span)

    def advance(mut self, mut plane: PixelPlane) raises -> Bool:
        """At most one brush segment per call. A failed preview cannot be resumed."""
        if self._failed:
            raise Error("Guide stroke was cancelled")
        if self._cursor.done():
            return True
        try:
            var p = self._cursor.next()
            var x = p.x-self._x
            var y = p.y-self._y
            var work = 0
            if self._tips:
                work = self._tips.value().guide_point(plane,x,y,p.start)
            else:
                if p.start:
                    self._brush.lift()
                _ = self._brush.draw_budgeted(plane,x,y,1,work)
            self._remaining -= work
            if self._remaining < 0:
                raise Error("Try a shorter guide or a smaller brush")
            return self._cursor.done()
        except error:
            self._failed = True
            plane.cancel()
            raise error
