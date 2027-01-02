"""SVG output with fixed buffering, independent of mark/page length.

No mark or document string is retained. The source is inspected before each
mark, then encoded in bounded fragments. Unlike SvgInkWriter, failures may
leave a partial document in the sink: write a temporary destination and only
publish after finish_page succeeds and the host has flushed/closed it.
"""
from std.collections import List
from moxi import host_documents as docs
from std.math import floor, isfinite, sqrt
from moxi.compositing import BlendMode
from .ink import InkVertex, ink_quad
from .svg_ink import SvgInkStats, SVG_INK_MAX_POINTS, _number, _paint

comptime SVG_STREAM_DEFAULT_CHUNK = 4096
comptime SVG_STREAM_MAX_CHUNK = 65536
comptime SVG_STREAM_MAX_BYTES = 1 << 40
comptime SVG_STREAM_MAX_BURST = 4096
# Conservative queue reservation per advance: 1024*(max_points+1)+chunk.
comptime SVG_STREAM_VERTEX_BYTES = 1024


trait SvgByteSink(Movable, Deinitable):
    """Consume 1..len(data) bytes, or raise/return <=0 on failure.

    Positive short writes are retried. Must consume synchronously, without
    retaining the borrowed span. A C adapter should retry EINTR internally;
    return an error for EAGAIN unless it can wait itself. Flush/close/durability
    and destination lifetime belong to the host, outside this portable API.
    """
    def write(mut self, data: Span[UInt8, _]) raises -> Int:
        ...


struct HostedSvgSink(SvgByteSink):
    """Write to the current window's active export."""
    def __init__(out self):
        pass

    def write(mut self, data: Span[UInt8, _]) raises -> Int:
        return docs.write_svg(data)


@fieldwise_init
struct SvgStreamState(Equatable, ImplicitlyCopyable):
    var value: Int
    comptime NEW = Self(0)
    comptime OPEN = Self(1)
    comptime FINISHED = Self(2)
    comptime FAILED = Self(3)
    comptime MARK = Self(4)


struct SvgStream[S: SvgByteSink](Movable):
    var sink: Self.S
    var buffer: List[UInt8]
    var buffered: Int
    var max_buffered: Int
    var max_bytes: Int
    var exceeded_limit: Bool
    var accepted: Int
    var delivered: Int
    var write_calls: Int
    var state: SvgStreamState
    var exact: Bool
    var layer_open: Bool
    var compact_integrals: Bool
    var gradients: Int

    def __init__(out self, var sink: Self.S, max_bytes: Int = SVG_STREAM_MAX_BYTES,
                 chunk_bytes: Int = SVG_STREAM_DEFAULT_CHUNK,
                 exact: Bool = False, compact_integrals: Bool = False) raises:
        if max_bytes < 0 or max_bytes > SVG_STREAM_MAX_BYTES or chunk_bytes < 64 or chunk_bytes > SVG_STREAM_MAX_CHUNK:
            raise Error("Invalid SVG stream bounds")
        self.sink = sink^
        self.buffer = List[UInt8](length=chunk_bytes,fill=0)
        self.buffered = 0
        self.max_buffered = 0
        self.max_bytes = max_bytes
        self.exceeded_limit = False
        self.accepted = 0
        self.delivered = 0
        self.write_calls = 0
        self.state = SvgStreamState.NEW
        self.exact = exact
        self.layer_open = False
        self.compact_integrals = compact_integrals
        self.gradients = 0

    def flush(mut self) raises:
        if self.state == SvgStreamState.FAILED:
            raise Error("SVG stream failed")
        var offset = 0
        try:
            while offset < self.buffered:
                self.write_calls += 1
                var n = self.sink.write(self.buffer[offset:self.buffered])
                if n <= 0 or n > self.buffered-offset:
                    raise Error("SVG sink write failed or returned an invalid count")
                offset += n
                self.delivered += n
        except error:
            self.state = SvgStreamState.FAILED
            raise error
        self.buffered = 0

    def _emit(mut self, value: String) raises:
        self._emit_bytes(value.as_bytes())

    def _emit_bytes(mut self, bytes: Span[UInt8, _]) raises:
        if self.state == SvgStreamState.FAILED or self.state == SvgStreamState.FINISHED:
            raise Error("SVG stream is not writable")
        if len(bytes) > self.max_bytes-self.accepted:
            self.exceeded_limit = True
            self.state = SvgStreamState.FAILED
            raise Error("SVG stream byte bound exceeded")
        self.accepted += len(bytes)
        var offset = 0
        while offset < len(bytes):
            if self.buffered == len(self.buffer):
                self.flush()
            var n = min(len(bytes)-offset,len(self.buffer)-self.buffered)
            # This span belongs to the caller. Its remaining bytes and
            # the free tail of the stream buffer both contain at least n.
            self.buffer[self.buffered:self.buffered+n].copy_from(bytes[offset:offset+n])
            offset += n
            self.buffered += n
            self.max_buffered = max(self.max_buffered,self.buffered)

    def begin_page(mut self, width: Float64, height: Float64) raises:
        if self.state != SvgStreamState.NEW:
            raise Error("SVG stream already started")
        if not isfinite(width) or not isfinite(height) or width <= 0 or height <= 0:
            self.state = SvgStreamState.FAILED
            raise Error("Invalid SVG stream page")
        self._emit(String('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ',width,' ',height,'">\n'))
        self.state = SvgStreamState.OPEN

    def begin_layer(mut self, index: Int, opacity: Int, clipped: Bool = False, mode: BlendMode = BlendMode.NORMAL) raises:
        if self.state != SvgStreamState.OPEN or self.layer_open or not mode.valid() or index < 0 or not 1 <= opacity <= 100:
            raise Error("Invalid layer")
        self._emit(String('<g xmlns:inkscape="http://www.inkscape.org/namespaces/inkscape"',
                          ' inkscape:groupmode="layer" inkscape:label="Layer ',index+1,
                          '" id="layer',index+1,'" opacity="',Float64(opacity)/100,'"'))
        if mode != BlendMode.NORMAL:
            self._emit(String(' style="mix-blend-mode:',mode.css(),'"'))
        if clipped:
            self._emit(String(' clip-path="url(#inkClip',index+1,')"'))
        self._emit('>\n')
        self.layer_open = True

    def end_layer(mut self) raises:
        if self.state != SvgStreamState.OPEN or not self.layer_open:
            raise Error("No open layer")
        self._emit('</g>\n')
        self.layer_open = False

    def _num(self, value: Float64, exact: Bool) -> String:
        if exact and self.compact_integrals and abs(value) <= 9007199254740991.0 and value == floor(value):
            return String(Int(value))
        return _number(value,exact)

    def _xy(self, x: Float64, y: Float64, exact: Bool) -> String:
        return String(self._num(x,exact),' ',self._num(y,exact))

    def _mark_header(mut self, points: List[InkVertex], color: UInt32,
                     stats: SvgInkStats, offset_x: Float64, offset_y: Float64) raises:
        var exact = stats.exact_fallback
        if offset_x != 0 or offset_y != 0:
            self._emit(String('<g transform="translate(',self._num(offset_x,True),' ',self._num(offset_y,True),')">'))
        var opacity = String()
        if (color&255) != 255:
            opacity = String(' opacity="',Float64(color&255)/255,'"')
        if stats.centerline:
            self._emit(String('<path fill="none" stroke="',_paint(color),'" stroke-width="',
                              self._num(points[0].width,exact),'" stroke-linecap="round" stroke-linejoin="round"',opacity,' d="M'))
        else:
            self._emit(String('<path fill="',_paint(color),'"',opacity,' d="'))

    def _mark_vertex(mut self, points: List[InkVertex], i: Int, stats: SvgInkStats, filled: Bool) raises:
        var exact = stats.exact_fallback
        var v = points[i]
        if filled:
            # Keep exact coordinates for closed outlines. Even a small rounding
            # error can change winding at a crossing or erase a tiny hole.
            self._emit(String("M" if i == 0 else "L", self._xy(v.x, v.y, True)))
        elif stats.centerline:
            if i == 1:
                self._emit("L")
            elif i > 1:
                self._emit(" ")
            self._emit(self._xy(v.x,v.y,exact))
        else:
            if i > 0:
                var q = ink_quad(points[i-1],v)
                self._emit(String('M',self._xy(q.a.x,q.a.y,exact),'L',self._xy(q.b.x,q.b.y,exact),' ',
                                  self._xy(q.c.x,q.c.y,exact),' ',self._xy(q.d.x,q.d.y,exact),'Z'))
            var radius = v.width/2
            if not exact:
                radius = floor(radius*1000+0.5)/1000
            var diameter = 2*radius
            self._emit(String('M',self._xy(v.x-radius,v.y,exact),'a',self._xy(radius,radius,exact),
                              ' 0 1 1 ',self._num(diameter,exact),' 0a',self._xy(radius,radius,exact),
                              ' 0 1 1 ',self._num(-diameter,exact),' 0Z'))

    def _mark_footer(mut self, translated: Bool) raises:
        self._emit('"/>\n')
        if translated:
            self._emit('</g>\n')

    def append_mark(mut self, points: List[InkVertex], color: UInt32,
                    offset_x: Float64 = 0, offset_y: Float64 = 0) raises -> SvgInkStats:
        """Synchronous convenience; the same cursor owns all encoding logic.

        Use SvgMarkCursor.advance instead for bounded work per event-loop turn.
        """
        if self.state != SvgStreamState.OPEN:
            raise Error("SVG stream page is not open")
        try:
            var cursor = SvgMarkCursor(len(points),color,offset_x,offset_y)
            while not cursor.advance(self,points,SVG_STREAM_MAX_BURST):
                pass
            return cursor.stats
        except error:
            self.state = SvgStreamState.FAILED
            raise error

    def finish_page(mut self) raises:
        if self.state != SvgStreamState.OPEN or self.layer_open:
            raise Error("SVG stream page is not open")
        self._emit('</svg>\n')
        self.flush()
        self.state = SvgStreamState.FINISHED


@fieldwise_init
struct SvgMarkPhase(Equatable, ImplicitlyCopyable):
    var value: Int
    comptime CLASSIFY = Self(0)
    comptime EMIT = Self(1)
    comptime DONE = Self(2)
    comptime FAILED = Self(3)


struct SvgMarkCursor(Movable):
    """Resumable preflight + emission of one immutable source list.

    Both phases share max_points per advance, plus constant header/footer
    work. A vertex is inspected/emitted only once. No source copy, temporary
    mark string, or O(N) setup. Keep the same source storage and stream for
    every call; cancel by dropping cursor/stream on document revision change.
    Do not interleave another mark or finish_page until this cursor completes.
    Encoder memory is bounded; source and sink-owned memory are excluded.
    """
    var stats: SvgInkStats
    var color: UInt32
    var offset_x: Float64
    var offset_y: Float64
    var phase: SvgMarkPhase
    var classified: Int
    var emitted: Int
    var last_classified: Int
    var last_emitted: Int
    var uniform: Bool
    var filled: Bool
    var stream_identity: Int
    var source_identity: Int
    var started_at: Int

    def __init__(out self, point_count: Int, color: UInt32,
                 offset_x: Float64 = 0, offset_y: Float64 = 0, filled: Bool = False) raises:
        self.filled = filled
        if point_count < (3 if filled else 1) or point_count > SVG_INK_MAX_POINTS:
            raise Error("Invalid SVG point count")
        if not isfinite(offset_x) or not isfinite(offset_y) or abs(offset_x)>1e12 or abs(offset_y)>1e12:
            raise Error("Invalid SVG mark offset")
        self.stats = SvgInkStats(0,point_count,False,False)
        self.color = color
        self.offset_x = offset_x
        self.offset_y = offset_y
        self.phase = SvgMarkPhase.CLASSIFY
        self.classified = 0
        self.emitted = 0
        self.last_classified = 0
        self.last_emitted = 0
        self.uniform = True
        self.stream_identity = 0
        self.source_identity = 0
        self.started_at = -1

    def _inspect(mut self, points: List[InkVertex], i: Int) raises:
        # Same rules as svg_ink._classify, applied one vertex at a time.
        var p = points[i]
        if not isfinite(p.x) or not isfinite(p.y) or not isfinite(p.width) or abs(p.x)>1e12 or abs(p.y)>1e12 or p.width<0 or p.width>1e6:
            raise Error("Invalid SVG ink vertex")
        self.uniform = self.uniform and p.width == points[0].width
        self.stats.exact_fallback = self.stats.exact_fallback or p.width<0.01 or abs(p.x)>1e9 or abs(p.y)>1e9
        if i > 0:
            var dx = p.x-points[i-1].x
            var dy = p.y-points[i-1].y
            var length2 = dx*dx+dy*dy
            self.stats.exact_fallback = self.stats.exact_fallback or length2 < 0.0001
            if i > 1:
                var ax = points[i-1].x-points[i-2].x
                var ay = points[i-1].y-points[i-2].y
                self.stats.exact_fallback = self.stats.exact_fallback or ax*dx+ay*dy <= 0.2*sqrt((ax*ax+ay*ay)*length2)

    def advance[S: SvgByteSink](mut self, mut stream: SvgStream[S],
                               points: List[InkVertex], max_points: Int = 256) raises -> Bool:
        """True on completion; budget counts classification + emission vertices.

        A synchronous sink may block independently of this compute budget.
        A bounded nonblocking queue sink should reserve at least
        1024*(max_points+1)+chunk_bytes free bytes before calling advance.
        Errors poison both objects. No mark bytes precede complete validation.
        Mutating controls/source invalidates this cursor's contract.
        """
        self.last_classified = 0
        self.last_emitted = 0
        if self.phase == SvgMarkPhase.DONE:
            return True
        try:
            if self.phase == SvgMarkPhase.FAILED or max_points < 1 or max_points > SVG_STREAM_MAX_BURST:
                raise Error("Invalid SVG cursor phase or vertex budget")
            if len(points) != self.stats.source_points:
                raise Error("SVG cursor source size changed")
            var stream_id = Int(stream.buffer.unsafe_ptr())
            var source_id = Int(points.unsafe_ptr())
            if self.started_at < 0:
                if stream.state != SvgStreamState.OPEN:
                    raise Error("SVG stream page is not open")
                self.stream_identity = stream_id
                self.source_identity = source_id
                self.started_at = stream.accepted
                self.stats.exact_fallback = stream.exact
                stream.state = SvgStreamState.MARK
            elif stream.state != SvgStreamState.MARK or self.stream_identity != stream_id or self.source_identity != source_id:
                raise Error("SVG cursor source or stream changed")
            var remaining = max_points
            while remaining > 0 and self.classified < len(points):
                self._inspect(points,self.classified)
                self.classified += 1
                self.last_classified += 1
                remaining -= 1
            if self.classified == len(points) and self.phase == SvgMarkPhase.CLASSIFY:
                self.stats.centerline = not self.filled and self.uniform and len(points)>1
                stream._mark_header(points,self.color,self.stats,self.offset_x,self.offset_y)
                self.phase = SvgMarkPhase.EMIT
            while remaining > 0 and self.phase == SvgMarkPhase.EMIT and self.emitted < len(points):
                stream._mark_vertex(points,self.emitted,self.stats,self.filled)
                self.emitted += 1
                self.last_emitted += 1
                remaining -= 1
            if self.emitted == len(points):
                if self.filled:
                    stream._emit("Z")
                stream._mark_footer(self.offset_x != 0 or self.offset_y != 0)
                self.stats.bytes = stream.accepted-self.started_at
                self.phase = SvgMarkPhase.DONE
                stream.state = SvgStreamState.OPEN
                return True
            return False
        except error:
            self.phase = SvgMarkPhase.FAILED
            stream.state = SvgStreamState.FAILED
            raise error
