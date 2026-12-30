"""Avoid writing a partial large editable SVG when its projection cannot fit."""
from .drawing_svg import DrawingSvgEncoder, DrawingSvgLimits
from .studio import Studio
from .svg_stream import SvgByteSink, SvgStream, SVG_STREAM_VERTEX_BYTES, SVG_STREAM_MAX_BURST


@fieldwise_init
struct SizePhase(ImplicitlyCopyable, Equatable):
    var value: Int
    comptime SCAN = Self(0)
    comptime COUNT = Self(1)
    comptime WRITE = Self(2)
    comptime DONE = Self(3)
    comptime FAILED = Self(4)


struct _CountBytes(SvgByteSink):
    def __init__(out self):
        pass

    def write(mut self, data: Span[UInt8, _]) raises -> Int:
        return len(data)


struct SizedDrawingSvg(Movable):
    """Reuse the normal metadata scan. Count actual bytes only at risk of overflow.

    The estimate never rejects a file. Both counting and writing use the same
    encoder, revision checks, slice budgets and hard byte cap. An unmeasured
    job can still fail at the sink. Publish only after successful completion.
    """
    var encoder: DrawingSvgEncoder
    var counter: Optional[SvgStream[_CountBytes]]
    var phase: SizePhase
    var expected_bytes: Int

    def __init__(out self, studio: Studio, width: Float64, height: Float64, max_bytes: Int) raises:
        self.encoder = DrawingSvgEncoder(studio, width, height, DrawingSvgLimits(max_file_bytes=max_bytes))
        self.counter = None
        self.phase = SizePhase.SCAN
        self.expected_bytes = -1

    def measuring(self) -> Bool:
        return self.phase == SizePhase.SCAN or self.phase == SizePhase.COUNT

    def _at_risk(self) -> Bool:
        ref e = self.encoder
        # Sparse compressed models can project to much larger PNGs.
        if len(e.images.table):
            return True
        var chars = 4*((e.archive_bytes+2)//3)
        var metadata = chars + (chars+75)//76
        var estimate = (metadata + 16384 + 512*e.layer_count + 16*e.boundaries.total
                        + SVG_STREAM_VERTEX_BYTES*e.point_count + 512*e.mark_count)
        return estimate > e.limits.max_file_bytes

    def advance[S: SvgByteSink](mut self, mut stream: SvgStream[S], studio: Studio,
                               max_points: Int = 512, max_marks: Int = 128) raises -> Bool:
        if self.phase == SizePhase.DONE:
            return True
        try:
            if self.phase == SizePhase.FAILED or max_points <= 0 or max_points > SVG_STREAM_MAX_BURST:
                raise Error("Invalid size check")
            if self.phase == SizePhase.SCAN:
                if stream.accepted or stream.max_bytes != self.encoder.limits.max_file_bytes:
                    raise Error("Size check needs a fresh matching output stream")
                if self.encoder.prepare(studio, max_marks):
                    if self._at_risk():
                        self.counter = Optional(SvgStream[_CountBytes](_CountBytes(), stream.max_bytes))
                        self.phase = SizePhase.COUNT
                    else:
                        self.phase = SizePhase.WRITE
                return False
            if self.phase == SizePhase.COUNT:
                if self.encoder.advance(self.counter.value(), studio, max_points, max_marks):
                    self.expected_bytes = self.counter.value().accepted
                    self.counter = None
                    self.encoder = DrawingSvgEncoder(studio, self.encoder.width, self.encoder.height,
                                                     self.encoder.limits)
                    self.phase = SizePhase.WRITE
                return False
            if not self.encoder.advance(stream, studio, max_points, max_marks):
                return False
            if self.expected_bytes >= 0 and self.expected_bytes != stream.accepted:
                raise Error("Measured SVG changed size")
            self.phase = SizePhase.DONE
            return True
        except error:
            self.phase = SizePhase.FAILED
            raise error
