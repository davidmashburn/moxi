"""Optional tilt-directed widths. No per-event allocation beyond LiveInk itself.

Angle uses a -30 degree ellipse and existing round disc caps/joins.
This option rotates its width response using Pencil azimuth, blends back to
Angle near perpendicular, and stores final widths in ordinary InkVertex data.
It does not claim to render the physical oriented elliptical nib footprint.
"""
from std.utils import StaticTuple
from std.math import sin, cos, sqrt, isfinite
from moxi_vector.ink import InkSample, LiveInk, InkState, BrushTip, ink_quad

comptime PENCIL: UInt32 = 1
comptime HAS_TILT: UInt32 = 4
comptime PI: Float64 = 3.14159265358979323846
comptime TILT_FULL: Float64 = PI * 55 / 180
comptime TILT_OFF: Float64 = PI * 80 / 180
comptime CORRECTION_SLOTS = LiveInk.CORRECTION_WINDOW + 2
comptime PREDICTION_SLOTS = LiveInk.MAX_PREDICTIONS


@fieldwise_init
struct TiltNib(TrivialRegisterPassable):
    var axis_x: Float64
    var axis_y: Float64
    var weight: Float64

    @staticmethod
    def fallback() -> Self:
        return Self(0, 0, 0)


def tilt_nib(altitude: Float64, azimuth: Float64, flags: UInt32) -> TiltNib:
    # Input angles are finite radians in the view's x-right/y-down coordinates.
    # Reject implausible angles before libm argument reduction. 4 turns permits
    # ordinary wrapped equivalents while bounding malformed giant arguments.
    if (
        (flags & (PENCIL | HAS_TILT)) != (PENCIL | HAS_TILT)
        or not isfinite(altitude)
        or not isfinite(azimuth)
        or altitude < 0
        or altitude > PI / 2 + 1e-6
        or abs(azimuth) > PI * 8
        or altitude >= TILT_OFF
    ):
        return TiltNib.fallback()
    var amount = min(Float64(1), (TILT_OFF - altitude) / (TILT_OFF - TILT_FULL))
    # Smoothstep keeps width response continuous at both confidence limits.
    amount = amount * amount * (3 - 2 * amount)
    return TiltNib(cos(azimuth), sin(azimuth), amount)


def _width_response(
    base: Float64, dx: Float64, dy: Float64, nib: TiltNib, prediction: Bool
) -> Float64:
    var length2 = dx * dx + dy * dy
    if length2 <= 1e-12:
        return base  # Match Angle contact/zero-tangent behavior exactly.
    var fixed_gain2: Float64 = 1
    if not prediction:
        var fixed = 0.5 * dx + 0.8660254037844386 * dy
        fixed_gain2 = 0.04 + 0.96 * fixed * fixed / length2
    if nib.weight == 0:
        return base * sqrt(fixed_gain2)  # Same arithmetic as frozen Angle.
    var cross = dx * nib.axis_y - dy * nib.axis_x
    var gain2 = 0.04 + 0.96 * cross * cross / length2
    return base * sqrt(
        max(
            Float64(0.04),
            min(Float64(1), fixed_gain2 + (gain2 - fixed_gain2) * nib.weight),
        )
    )


def tilt_width(
    base: Float64, dx: Float64, dy: Float64, nib: TiltNib
) -> Float64:
    return _width_response(base, dx, dy, nib, False)


def tilt_prediction_width(
    base: Float64, dx: Float64, dy: Float64, nib: TiltNib
) -> Float64:
    # Exact frozen Angle predictions are round. Blend to that baseline rather
    # than to projected actual Angle, avoiding a discontinuity at TILT_OFF.
    return _width_response(base, dx, dy, nib, True)


struct TiltState(Movable):
    # Inline metadata only; no additional retained array per committed sample.
    var recent: StaticTuple[TiltNib, CORRECTION_SLOTS]
    var predicted: StaticTuple[TiltNib, PREDICTION_SLOTS]
    var count: Int

    def __init__(out self):
        self.recent = StaticTuple[TiltNib, CORRECTION_SLOTS](TiltNib.fallback())
        self.predicted = StaticTuple[TiltNib, PREDICTION_SLOTS](
            TiltNib.fallback()
        )
        self.count = 0

    def begin(mut self, mut ink: LiveInk):
        ink.begin()
        self.count = 0

    def attach_start(
        mut self,
        ink: LiveInk,
        altitude: Float64,
        azimuth: Float64,
        flags: UInt32,
    ) -> Bool:
        """Seed metadata after Studio.start accepted exactly one actual event.

        The first Angle point is already a pressure-width disc. This leaves
        source geometry/lifecycle untouched and avoids restarting Studio.live.
        Call once per successful stroke start, including finger fallback.
        """
        if (
            ink.state != InkState.ACTIVE
            or ink.brush.tip != BrushTip.ANGLED
            or len(ink.samples) != 1
            or len(ink.points) != 1
        ):
            return False
        self.count = 1
        self.recent[0] = tilt_nib(altitude, azimuth, flags)
        return True

    def append(
        mut self,
        mut ink: LiveInk,
        sample: InkSample,
        altitude: Float64,
        azimuth: Float64,
        flags: UInt32,
    ) -> Bool:
        if ink.brush.tip != BrushTip.ANGLED or self.count != len(ink.samples):
            return False
        var index = self.count
        if index > 0 and sample.id <= ink.samples[index - 1].id:
            index = -1
            for i in range(
                max(0, self.count - LiveInk.CORRECTION_WINDOW), self.count
            ):
                if ink.samples[i].id == sample.id:
                    index = i
                    break
            if index < 0:
                return False
        # LiveInk validates lifecycle, finite sample and correction timestamps.
        # Metadata changes only after its all-or-nothing acceptance decision.
        if not ink.append(sample):
            return False
        self.recent[index % CORRECTION_SLOTS] = tilt_nib(
            altitude, azimuth, flags
        )
        self.count = len(ink.samples)
        var first = max(0, index - 1)
        var stop = min(self.count, index + 2)
        # LiveInk already shaped every affected point with the fixed nib.
        # Keep its exact rounding and quads when all samples fall back.
        var tilted = False
        for i in range(first, stop):
            if self.recent[i % CORRECTION_SLOTS].weight == 0:
                continue
            tilted = True
            var a = ink.samples[max(0, i - 1)]
            var b = ink.samples[min(self.count - 1, i + 1)]
            var p = ink.points[i]
            p.width = tilt_width(
                ink.brush.response(a,ink.samples[i],b),
                b.x - a.x,
                b.y - a.y,
                self.recent[i % CORRECTION_SLOTS],
            )
            ink.points[i] = p
        if not tilted:
            return True
        for i in range(max(1, first), min(self.count, stop + 1)):
            ink.quads[i - 1] = ink_quad(ink.points[i - 1], ink.points[i])
        return True

    def _prediction_width(self, mut ink: LiveInk, index: Int):
        # Angle predictions currently use round pressure widths. Exact
        # fallback retains that behavior; valid tilt predicts the new response.
        var nib = self.predicted[index]
        if nib.weight == 0:
            return
        var a = (
            ink.samples[self.count - 1] if index
            == 0 else ink.predictions[index - 1]
        )
        var b = ink.predictions[min(index + 1, len(ink.predictions) - 1)]
        var p = ink.predicted_points[index]
        p.width = tilt_prediction_width(
            ink.brush.response(a,ink.predictions[index],b,prediction=True),
            b.x - a.x,
            b.y - a.y,
            nib,
        )
        ink.predicted_points[index] = p

    def append_prediction(
        mut self,
        mut ink: LiveInk,
        sample: InkSample,
        altitude: Float64,
        azimuth: Float64,
        flags: UInt32,
    ) -> Bool:
        if ink.brush.tip != BrushTip.ANGLED or self.count != len(ink.samples):
            return False
        var index = len(ink.predictions)
        if not ink.append_prediction(sample):
            return False
        self.predicted[index] = tilt_nib(altitude, azimuth, flags)
        var first = max(0, index - 1)
        for i in range(first, index + 1):
            self._prediction_width(ink, i)
        for i in range(first, index + 1):
            var previous = (
                ink.points[self.count - 1] if i
                == 0 else ink.predicted_points[i - 1]
            )
            ink.predicted_quads[i] = ink_quad(previous, ink.predicted_points[i])
        return True
