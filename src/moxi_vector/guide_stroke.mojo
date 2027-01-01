"""Incremental preview of a copied path on the current pixel layer."""
from std.math import ceil
from moxi.pixel_fade import BrushFade
from moxi.pixel_jitter import BrushJitter
from moxi.pixel_brush import PixelBrush, MAX_DIAMETER
from moxi.pixel_tiles import PixelPlane, MAX_SIDE
from moxi.pixel_tone import OFF
from .airbrush import Airbrush
from .pixel_angle import NibSettings
from .pixel_guide import PixelGuide, GuideCursor
from .pixel_symmetry import PixelSymmetry, CONTINUOUS
from .symmetry import Mirror
from .selection_trace import SelectionTrace


# Actual brush work covers scanlines and candidate pixels across all tips.
# The per-sample guard still applies, and a sparse plane has its own byte cap.
comptime MAX_STROKE_WORK = 1 << 28
comptime _TARGET_WORK = 1 << 16


struct GuideBrush(Movable):
    """Freeze the tip and its page-to-layer mapping before tracing starts."""
    var _span: Int
    var _brush: PixelBrush
    var _tips: Optional[PixelSymmetry]
    var _x: Float64
    var _y: Float64
    var _remaining: Int

    def __init__(out self, brush: PixelBrush, origin_x: Int = 0, origin_y: Int = 0,
                 mode: Mirror = Mirror.OFF, cx: Float64 = 0, cy: Float64 = 0, tilt: Int = 0,
                 spacing: Int = CONTINUOUS, air: Airbrush = Airbrush(), shape: NibSettings = NibSettings(),
                 budget: Int = MAX_STROKE_WORK, jitter: BrushJitter = BrushJitter(),
                 fade: BrushFade = BrushFade()) raises:
        if (not -MAX_SIDE <= origin_x <= MAX_SIDE or not -MAX_SIDE <= origin_y <= MAX_SIDE
                or not (brush.diameter > 0 and brush.diameter <= MAX_DIAMETER) or brush.cloning or brush.tone.kind != OFF
                or not fade.valid() or not jitter.valid() or not air.valid() or not shape.valid() or not 0 < budget <= MAX_STROKE_WORK):
            raise Error("Invalid guide brush")
        self._x = Float64(origin_x)
        self._y = Float64(origin_y)
        self._brush = brush
        self._tips = None
        self._remaining = budget
        var span = 64
        var spaced = (spacing != CONTINUOUS or air.active() or shape.active() or jitter.active()
                      or fade.active() or brush.texture.tip.active())
        if mode != Mirror.OFF or tilt or spaced:
            self._tips = PixelSymmetry(brush,mode,cx-self._x,cy-self._y,tilt,spacing,air=air,shape=shape,
                                       jitter=jitter,fade=fade)
            # Even at the minimum spacing of one pixel, yield frequently for wide or repeated tips.
            if spaced:
                # The corners of a rotated square can exceed its nominal diameter.
                var side = Int(ceil(brush.diameter*(1.415 if brush.texture.tip.active() else 1.0)))+4
                span = max(1,min(span,_TARGET_WORK//(side*side*mode.count())))
        self._span = span


struct GuideStroke(Movable):
    """Caller opens the transaction. A centered selection stroke needs an unclipped plane."""
    var _cursor: Optional[GuideCursor]
    var _trace: Optional[SelectionTrace]
    var _ink: GuideBrush
    var _failed: Bool
    var selection: Bool

    def __init__(out self, guide: PixelGuide, brush: PixelBrush, origin_x: Int = 0, origin_y: Int = 0,
                 mode: Mirror = Mirror.OFF, cx: Float64 = 0, cy: Float64 = 0, tilt: Int = 0,
                 spacing: Int = CONTINUOUS, air: Airbrush = Airbrush(), shape: NibSettings = NibSettings(),
                 budget: Int = MAX_STROKE_WORK, jitter: BrushJitter = BrushJitter(),
                 fade: BrushFade = BrushFade()) raises:
        self = Self(guide,GuideBrush(brush,origin_x,origin_y,mode,cx,cy,tilt,spacing,air,shape,budget,jitter,fade))

    def __init__(out self, guide: PixelGuide, var ink: GuideBrush) raises:
        self._ink = ink^
        self._cursor = GuideCursor(guide,self._ink._span)
        self._trace = None
        self._failed = False
        self.selection = False

    def __init__(out self, var trace: SelectionTrace, var ink: GuideBrush):
        self._ink = ink^
        self._cursor = None
        self._trace = trace^
        self._failed = False
        self.selection = True

    def advance(mut self, mut plane: PixelPlane) raises -> Bool:
        """At most one brush segment per call. A failed preview cannot be resumed."""
        if self._failed:
            raise Error("Guide stroke was cancelled")
        try:
            if self._trace:
                if self._trace.value().advance(16):
                    var trace = self._trace.take()
                    var guide = PixelGuide(trace^)
                    self._cursor = GuideCursor(guide,self._ink._span)
                return False
            ref cursor = self._cursor.value()
            if cursor.done():
                return True
            var p = cursor.next()
            ref ink = self._ink
            var x = p.x-ink._x
            var y = p.y-ink._y
            var work = 0
            if ink._tips:
                work = ink._tips.value().guide_point(plane,x,y,p.start)
            else:
                if p.start:
                    ink._brush.lift()
                _ = ink._brush.draw_budgeted(plane,x,y,1,work)
            ink._remaining -= work
            if ink._remaining < 0:
                raise Error("Try a shorter guide or a smaller brush")
            return cursor.done()
        except error:
            self._failed = True
            plane.cancel()
            raise error
