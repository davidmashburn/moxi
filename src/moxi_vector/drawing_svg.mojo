"""Canonical editable drawing SVG: streamed model first, verified projection next.

This API is for an explicit Save editable SVG action: hidden-layer author data
is included in metadata, but never in the visible projection. Existing plain
export remains separate. Erased marks, undo/redo/history, live/predicted ink,
selection and tool settings are omitted. Global slots compact on import.

An FNV-1a trailer detects accidental metadata damage, including hidden data.
Only this canonical format is accepted, with exact byte-for-byte regenerated
projection and EOF verification; this is not general XML import or authenticated
provenance. A self-consistent producer of this format is also accepted. No XML
entities, arbitrary tags, styles, links or external resources are interpreted.

No full SVG or extra mark buffer. Encoder uses SvgMarkCursor; decoder stages a new
Studio, then compares its projection against the same sequential source. Host
I/O and durability belong to caller. Use immutable committed geometry and cancel
on revision or direct transient changes. Decoder is intended for a worker queue:
point reservations and moving a completed giant mark can exceed a frame budget.
"""
from std.collections import List
from std.math import isfinite
from std.memory import bitcast
from .gradient import Gradient, Interior, MAX_INTERIOR
from moxi.compositing import BlendMode
from .ink import InkVertex
from .studio import MAX_CLIP_KNOTS, validate_clip
from .bezier import encode_bezier, decode_bezier, bezier_frame_bytes, bezier_frame_length
from .studio import DrawingSvgProjection, PlainSvgProjection, MAX_PATH_KNOTS
from .pixel_table import table_size, header_size
from .svg_planes import PlaneWriter, PlaneReader
from .bezier import BezierPath, BezierKnot, BezierKind
from .studio import MAX_DRAWING_MARKS, Studio, Mark, Layer, LayerStyle, Placement, Translation
from .visibility import PaintVisibility
from .archive import _page_valid, _vertex_valid
from .svg_stream import SvgByteSink, SvgStream, SvgStreamState, SVG_STREAM_MAX_BURST

comptime DRAWING_SVG_MAX_ARCHIVE_BYTES = 110*1024*1024
comptime DRAWING_SVG_MAX_MARK_POINTS = 600000
comptime DRAWING_SVG_MAX_LAYERS = 64
# Add this fixed allowance to SvgMarkCursor's per-vertex queue reservation.
comptime DRAWING_SVG_FIXED_BURST_BYTES = 16384
comptime _CHECKSUM_SEED: UInt64 = 14695981039346656037
comptime _CHECKSUM_PRIME: UInt64 = 1099511628211
comptime _MAGIC: UInt64 = 0x3147565349584f4d
comptime _PIXEL_LAYERS: UInt64 = 8
comptime _BLENDED_LAYERS: UInt64 = 4
comptime _CLIPPED_LAYERS: UInt64 = 2
comptime _FRAME_STRIDE = 64
comptime _MAX_CLIP_FRAME = 32+49*MAX_CLIP_KNOTS
comptime _ORDERED_LAYERS: UInt64 = 1
comptime _LAYER: UInt64 = 0x5259414c
comptime _MARK: UInt64 = 0x4b52414d
comptime _MARKER = '<metadata id="moxi-drawing-v1">'
comptime _OPEN = _MARKER + "\n"
comptime _CLOSE = '</metadata>\n'
comptime _ALPHABET = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/'


def has_drawing_metadata(prefix: Span[UInt8, _]) -> Bool:
    """Canonical editable files place this marker on the second line.
    A damaged editable file must never silently fall back to plain paths.
    Inspect bytes directly because a prefix may end inside a UTF-8 scalar.
    """
    var marker = String(_MARKER)
    var bytes = marker.as_bytes()
    for offset in range(len(prefix) - len(bytes) + 1):
        if prefix[offset] == bytes[0]:
            var matched = True
            for i in range(1, len(bytes)):
                if prefix[offset+i] != bytes[i]:
                    matched = False
                    break
            if matched:
                return True
    return False


struct DrawingSvgLimits(ImplicitlyCopyable):
    var max_file_bytes: Int
    var max_archive_bytes: Int
    var max_marks: Int
    var max_points_per_mark: Int
    var max_layers: Int
    var read_chunk_bytes: Int

    def __init__(out self, max_file_bytes: Int = 1024*1024*1024,
                 max_archive_bytes: Int = DRAWING_SVG_MAX_ARCHIVE_BYTES,
                 max_marks: Int = MAX_DRAWING_MARKS, max_points_per_mark: Int = DRAWING_SVG_MAX_MARK_POINTS,
                 max_layers: Int = DRAWING_SVG_MAX_LAYERS, read_chunk_bytes: Int = 8192):
        self.max_file_bytes = max_file_bytes
        self.max_archive_bytes = max_archive_bytes
        self.max_marks = max_marks
        self.max_points_per_mark = max_points_per_mark
        self.max_layers = max_layers
        self.read_chunk_bytes = read_chunk_bytes

    def valid(self) -> Bool:
        return (128<=self.max_file_bytes<=1<<40 and 88<=self.max_archive_bytes<=DRAWING_SVG_MAX_ARCHIVE_BYTES
                and 0<=self.max_marks<=MAX_DRAWING_MARKS and 1<=self.max_points_per_mark<=DRAWING_SVG_MAX_MARK_POINTS
                and 1<=self.max_layers<=DRAWING_SVG_MAX_LAYERS and 64<=self.read_chunk_bytes<=65536)


# A pen knot occupies three 24-byte rows. The first stores anchor and stroke
# width. The handles use the width lane for a segment tag and a reserved one.
# Older readers reject the unfamiliar frame kind before consuming any points.
comptime OPEN_CURVE = 2
comptime CLOSED_CURVE = 3
comptime OPEN_FILL = 4
comptime CLOSED_FILL = 5
comptime BORDERED_FILL = 6
comptime LINEAR_FILL = 7
comptime STOP_COUNT_SHIFT = 5
comptime STOP_ALPHA = 1 << 8
comptime RADIAL_FILL = 8
comptime EVEN_ODD = 16


def _row_count(studio: Studio, mark: Mark) -> Int:
    if mark.curve >= 0:
        var row = Int(mark.curve)
        var ramp = studio.gradients.get(row)
        return 3*studio.curves[row].count()+ramp.stops.count()+(3 if ramp.radial else (2 if ramp.end else 0))
    return len(mark.points)


def _curve_row(path: BezierPath, width: Float64, row: Int) raises -> InkVertex:
    var k = path.knot(row//3)
    if row%3 == 0:
        return InkVertex(k.x,k.y,width)
    if row%3 == 1:
        return InkVertex(k.in_x,k.in_y,Float64(1+k.outgoing.value))
    return InkVertex(k.out_x,k.out_y,Float64(2 if k.loop else 1))


def _restore_curve(rows: List[InkVertex], closed: Bool) raises -> BezierPath:
    var path = BezierPath(MAX_PATH_KNOTS)
    var start = 0
    for i in range(0,len(rows),3):
        var a = rows[i]
        var b = rows[i+1]
        var c = rows[i+2]
        if a.width != rows[0].width or (b.width != 1 and b.width != 2) or (c.width != 1 and c.width != 2):
            raise Error("Invalid curve control rows")
        path.append_knot(BezierKnot(a.x,a.y,b.x,b.y,c.x,c.y,BezierKind(Int(b.width)-1)))
        if c.width == 2:
            path.close_loop(start)
            start = path.count()
    path.set_closed(closed)
    path.validate_loops()
    return path^


def _point_valid(p: InkVertex) -> Bool:
    return _vertex_valid(p) and abs(p.x)<=1e12 and abs(p.y)<=1e12 and p.width<=1e6


def _offset_valid(x: Float64, y: Float64) -> Bool:
    return isfinite(x) and isfinite(y) and abs(x)<=1e10 and abs(y)<=1e10


def _root(width: Float64, height: Float64) -> String:
    return String('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ',width,' ',height,'">\n')


@fieldwise_init
struct DrawingSvgPhase(Equatable, ImplicitlyCopyable):
    var value: Int
    comptime PREFLIGHT = Self(0)
    comptime MODEL = Self(1)
    comptime PROJECTION = Self(2)
    comptime DONE = Self(3)
    comptime FAILED = Self(4)
    comptime TAKEN = Self(5)


struct _Base64Writer(Movable):
    # One 76-character line encodes exactly 57 bytes. Keep the checksum
    # current even when the final line is only partially assembled.
    var raw: List[UInt8]
    var count: Int
    var line: List[UInt8]
    var checksum: UInt64

    def __init__(out self):
        self.raw = List[UInt8](length=57,fill=0)
        self.count = 0
        self.line = List[UInt8](length=77,fill=0)
        self.checksum = _CHECKSUM_SEED

    def _flush_line[S: SvgByteSink](mut self, mut stream: SvgStream[S]) raises:
        var chars = _ALPHABET.as_bytes()
        var groups = (self.count+2)//3
        for i in range(self.count,groups*3):
            self.raw[i] = 0
        for i in range(groups):
            var a = self.raw[3*i]
            var b = self.raw[3*i+1]
            var c = self.raw[3*i+2]
            self.line[4*i] = chars[Int(a>>2)]
            self.line[4*i+1] = chars[Int(((a&3)<<4)|(b>>4))]
            self.line[4*i+2] = chars[Int(((b&15)<<2)|(c>>6))]
            self.line[4*i+3] = chars[Int(c&63)]
        var end = groups*4
        for i in range(groups*3-self.count):
            self.line[end-1-i] = 61
        self.line[end] = 10
        stream._emit_bytes(self.line[:end+1])
        self.count = 0

    @always_inline
    def put[S: SvgByteSink](mut self, mut stream: SvgStream[S], value: UInt64, count: Int) raises:
        for i in range(count):
            var byte = UInt8((value>>UInt64(8*i))&255)
            self.checksum = (self.checksum^UInt64(byte))*_CHECKSUM_PRIME
            self.raw[self.count] = byte
            self.count += 1
            if self.count == 57:
                self._flush_line(stream)

    def finish[S: SvgByteSink](mut self, mut stream: SvgStream[S]) raises:
        if self.count:
            self._flush_line(stream)


struct BoundaryFrames(Movable):
    # One short frame at a time, charged in 64-byte chunks to each slice.
    var sizes: List[Int]
    var layer: Int
    var data: List[UInt8]
    var index: Int
    var total: Int

    def __init__(out self):
        self.sizes = List[Int]()
        self.layer = 0
        self.data = List[UInt8]()
        self.index = 0
        self.total = 0

    def add(mut self, size: Int):
        self.sizes.append(size)
        self.total += size


struct DrawingSvgEncoder(Movable):
    var limits: DrawingSvgLimits
    var phase: DrawingSvgPhase
    var width: Float64
    var height: Float64
    var revision: UInt64
    var source_identity: Int
    var source_count: Int
    var layer_count: Int
    var current_layer: Int
    var boundaries: BoundaryFrames
    var images: PlaneWriter
    var scan: Int
    var mark_count: Int
    var point_count: Int
    var archive_bytes: Int
    var vertex: Int
    var mark_open: Bool
    var b64: _Base64Writer
    var projection: PlainSvgProjection
    var last_points: Int
    var last_marks: Int

    def __init__(out self, studio: Studio, width: Float64, height: Float64,
                 limits: DrawingSvgLimits = DrawingSvgLimits()) raises:
        if studio.pixel_target >= 0:
            raise Error("Finish the pixel edit before saving")
        if (not limits.valid() or not _page_valid(width,height) or not 1<=len(studio.layers)<=limits.max_layers
                or not 0<=studio.current_layer<len(studio.layers)):
            raise Error("Invalid editable drawing limits/page/layers")
        studio.order.validate(len(studio.layers))
        for i in range(len(studio.layers)):
            if not studio.layers[i].style.mode.valid() or not 1<=studio.layers[i].style.opacity<=100:
                raise Error("Invalid editable layer opacity")
        self.limits = limits
        self.phase = DrawingSvgPhase.PREFLIGHT
        self.width = width
        self.height = height
        self.revision = studio.revision
        self.source_identity = studio.marks.storage_identity()
        self.source_count = len(studio.marks)
        self.layer_count = len(studio.layers)
        self.current_layer = studio.current_layer
        self.scan = 0
        self.mark_count = 0
        self.point_count = 0
        self.boundaries = BoundaryFrames()
        for i in range(self.layer_count):
            ref path = studio.layers[i].boundary
            if path.count():
                if not path.closed or path.count() > MAX_CLIP_KNOTS:
                    raise Error("Invalid layer clip")
                self.boundaries.add(bezier_frame_bytes(path))
            else:
                self.boundaries.add(0)
        self.images = PlaneWriter(studio)
        self.archive_bytes = 72+16*self.layer_count+self.boundaries.total+len(self.images.table)
        self.vertex = 0
        self.mark_open = False
        self.b64 = _Base64Writer()
        self.projection = PlainSvgProjection(width,height)
        self.last_points = 0
        self.last_marks = 0

    def _start[S: SvgByteSink](mut self, mut stream: SvgStream[S], studio: Studio) raises:
        if stream.state != SvgStreamState.NEW or self.archive_bytes>self.limits.max_archive_bytes:
            raise Error("Editable drawing stream already started or model cap")
        stream.max_bytes = min(stream.max_bytes,self.limits.max_file_bytes)
        stream.exact = True
        stream.compact_integrals = True
        stream.begin_page(self.width,self.height)
        stream._emit(_OPEN)
        self.b64.put(stream,_MAGIC,8)
        self.b64.put(stream,1,4)
        var ordered = studio.order.changed(self.layer_count)
        var features = _ORDERED_LAYERS if ordered else UInt64(0)
        if len(self.images.table):
            features |= _PIXEL_LAYERS
        if self.boundaries.total:
            features |= _CLIPPED_LAYERS
        for i in range(self.layer_count):
            if studio.layers[i].style.mode != BlendMode.NORMAL:
                features |= _BLENDED_LAYERS
        self.b64.put(stream,features,4)
        self.b64.put(stream,bitcast[DType.uint64](self.width),8)
        self.b64.put(stream,bitcast[DType.uint64](self.height),8)
        self.b64.put(stream,UInt64(self.layer_count),4)
        self.b64.put(stream,UInt64(self.current_layer),4)
        self.b64.put(stream,UInt64(self.mark_count),8)
        self.b64.put(stream,UInt64(self.point_count),8)
        self.b64.put(stream,UInt64(self.archive_bytes),8)
        for i in range(self.layer_count):
            var style = studio.layers[i].style
            self.b64.put(stream,_LAYER,4)
            self.b64.put(stream,UInt64(i),4)
            var flags = Int(style.visible)+2*Int(style.locked)
            if ordered:
                flags |= studio.order.at(i) << 2
            flags |= self.boundaries.sizes[i] << 8
            self.b64.put(stream,UInt64(flags),4)
            self.b64.put(stream,UInt64(style.opacity | (style.mode.value << 8)),4)

    def _prepare(mut self, studio: Studio, max_marks: Int) raises -> Bool:
        if not self.images.measured:
            self.archive_bytes += self.images.measure(studio)
            if self.archive_bytes > self.limits.max_archive_bytes:
                raise Error("Editable pixel model cap")
            if not self.images.measured:
                return False
        while self.scan < len(studio.marks) and self.last_marks < max_marks:
            ref mark = studio.marks[self.scan]
            if not mark.hidden:
                var n = _row_count(studio,mark)
                if (n<(3 if mark.filled else 1) or n>self.limits.max_points_per_mark
                        or mark.layer<0 or mark.layer>=self.layer_count or studio.is_pixel(mark.layer)):
                    raise Error("Invalid editable mark")
                self.mark_count += 1
                self.point_count += n
                self.archive_bytes += 64+24*n
                if self.mark_count>self.limits.max_marks or self.archive_bytes>self.limits.max_archive_bytes:
                    raise Error("Editable model cap")
            self.scan += 1
            self.last_marks += 1
        return self.scan == len(studio.marks)

    def prepare(mut self, studio: Studio, max_marks: Int = 64) raises -> Bool:
        """Measure compressed tiles and mark counts before emitting any bytes.

        Optional export planners can inspect counts before choosing a counting
        sink. Ordinary advance uses the same scan, preserving its call contract.
        """
        self.last_points = 0
        self.last_marks = 0
        try:
            if (self.phase != DrawingSvgPhase.PREFLIGHT or max_marks < 1 or max_marks > 4096
                    or studio.pixel_target >= 0 or studio.revision != self.revision or studio.marks.storage_identity() != self.source_identity
                    or len(studio.marks) != self.source_count or len(studio.layers) != self.layer_count
                    or studio.current_layer != self.current_layer):
                raise Error("Editable drawing changed, failed or invalid prepare budget")
            return self._prepare(studio,max_marks)
        except error:
            self.phase = DrawingSvgPhase.FAILED
            raise error

    def advance[S: SvgByteSink](mut self, mut stream: SvgStream[S], studio: Studio,
                               max_points: Int = 256, max_marks: Int = 64) raises -> Bool:
        """Bounded compute over model vertices, classification and emission.

        max_marks additionally caps visited slots, including skipped erased
        marks, plus empty/hidden layer transitions. A nonblocking host queue
        should reserve 1024*(max_points+1)+chunk_bytes+16384 bytes beforehand;
        the fixed part covers up to 64 empty layer headers/model styles.
        Sink I/O may block. Geometry and controls must remain immutable.
        """
        self.last_points = 0
        self.last_marks = 0
        try:
            if (self.phase == DrawingSvgPhase.FAILED or max_points<1 or max_points>SVG_STREAM_MAX_BURST
                    or max_marks<1 or max_marks>4096 or studio.pixel_target >= 0 or studio.revision != self.revision
                    or studio.marks.storage_identity() != self.source_identity or len(studio.marks) != self.source_count
                    or len(studio.layers) != self.layer_count or studio.current_layer != self.current_layer):
                raise Error("Editable drawing changed, failed or invalid work budget")
            if self.phase == DrawingSvgPhase.DONE:
                return True
            if self.phase == DrawingSvgPhase.PREFLIGHT and self._prepare(studio,max_marks):
                self._start(stream,studio)
                self.scan = 0
                self.phase = DrawingSvgPhase.MODEL
            while self.phase == DrawingSvgPhase.MODEL and self.last_marks<max_marks:
                # A full directory of names and curve recipes can exceed the
                # fixed header burst. Charge it like the following tile frames.
                if self.images.table_index < len(self.images.table):
                    ref images = self.images
                    var start = images.table_index
                    var stop = min(len(images.table),start+_FRAME_STRIDE*(max_points-self.last_points))
                    for i in range(start,stop):
                        self.b64.put(stream,UInt64(images.table[i]),1)
                    images.table_index = stop
                    self.last_points += (stop-start+_FRAME_STRIDE-1)//_FRAME_STRIDE
                    if self.last_points == max_points:
                        return False
                if self.boundaries.layer < self.layer_count:
                    ref frames = self.boundaries
                    var size = frames.sizes[frames.layer]
                    if size:
                        if self.last_points == max_points:
                            return False
                        if not frames.index:
                            frames.data = encode_bezier(studio.layers[frames.layer].boundary)
                            if len(frames.data) != size:
                                raise Error("Changed layer clip")
                        var stop = min(size,frames.index+_FRAME_STRIDE)
                        for i in range(frames.index,stop):
                            self.b64.put(stream,UInt64(frames.data[i]),1)
                        self.last_points += 1
                        frames.index = stop
                        if stop < size:
                            continue
                        frames.index = 0
                    frames.layer += 1
                    continue
                if self.images.pending():
                    if self.last_points == max_points:
                        return False
                    ref images = self.images
                    if not images.index:
                        images.pack(studio)
                        self.b64.put(stream,UInt64(len(images.data)),4)
                    var stop = min(len(images.data),images.index+_FRAME_STRIDE*(max_points-self.last_points))
                    for i in range(images.index,stop):
                        self.b64.put(stream,UInt64(images.data[i]),1)
                    self.last_points += (stop-images.index+_FRAME_STRIDE-1)//_FRAME_STRIDE
                    images.index = stop
                    if stop == len(images.data):
                        images.index = 0
                        images.tile += 1
                    return False
                if self.scan == len(studio.marks):
                    var checksum = self.b64.checksum
                    self.b64.put(stream,checksum,8)
                    self.b64.finish(stream)
                    stream._emit(_CLOSE)
                    self.phase = DrawingSvgPhase.PROJECTION
                    break
                ref mark = studio.marks[self.scan]
                if mark.hidden:
                    self.scan += 1
                    self.last_marks += 1
                    continue
                if not self.mark_open:
                    var offset = studio.offset(self.scan)
                    if not _offset_valid(offset.x,offset.y):
                        raise Error("Invalid editable placement")
                    self.b64.put(stream,_MARK,4)
                    self.b64.put(stream,UInt64(mark.layer),4)
                    self.b64.put(stream,UInt64(mark.color),4)
                    var kind = Int(mark.filled)
                    var outline = UInt32(0)
                    var end = UInt32(0)
                    var fades = UInt64(0)
                    if mark.curve >= 0:
                        var closed = studio.curves[Int(mark.curve)].closed
                        if mark.filled:
                            outline = studio.curve_info[Int(mark.curve)].outline
                            end = studio.gradients.get(Int(mark.curve)).end
                            kind = BORDERED_FILL if outline else (CLOSED_FILL if closed else OPEN_FILL)
                            if end:
                                kind = RADIAL_FILL if studio.gradients.get(Int(mark.curve)).radial else LINEAR_FILL
                                var colors = studio.gradients.get(Int(mark.curve)).stops
                                kind |= colors.count() << STOP_COUNT_SHIFT
                                fades = colors.fades
                                if fades:
                                    kind |= STOP_ALPHA
                        else:
                            kind = CLOSED_CURVE if closed else OPEN_CURVE
                        if studio.curves[Int(mark.curve)].even_odd:
                            kind |= EVEN_ODD
                    self.b64.put(stream,UInt64(kind),4)
                    self.b64.put(stream,UInt64(_row_count(studio,mark)),8)
                    self.b64.put(stream,bitcast[DType.uint64](offset.x),8)
                    self.b64.put(stream,bitcast[DType.uint64](offset.y),8)
                    # Optional border and gradient colors use reserved words.
                    self.b64.put(stream,UInt64(outline),8)
                    self.b64.put(stream,UInt64(end),8)
                    self.b64.put(stream,fades,8)
                    self.mark_open = True
                var rows = _row_count(studio,mark)
                while self.vertex<rows and self.last_points<max_points:
                    var p: InkVertex
                    var row = Int(mark.curve)
                    if row < 0:
                        p = mark.points[self.vertex]
                    elif self.vertex < 3*studio.curves[row].count():
                        p = _curve_row(studio.curves[row],studio.curve_info[row].width,self.vertex)
                    else:
                        var ramp = studio.gradients.get(row)
                        var index = self.vertex-3*studio.curves[row].count()
                        if index == 0:
                            p = InkVertex(ramp.x,ramp.y,1)
                        elif index == 1:
                            p = InkVertex(ramp.u,ramp.v,1)
                        elif ramp.radial and index == 2:
                            p = InkVertex(ramp.sx,ramp.sy,1)
                        else:
                            var stop = index-(3 if ramp.radial else 2)
                            p = InkVertex(ramp.stops.offsets[stop],Float64(ramp.stops.colors[stop]),1)
                    if not _point_valid(p):
                        raise Error("Invalid editable vertex")
                    self.b64.put(stream,bitcast[DType.uint64](p.x),8)
                    self.b64.put(stream,bitcast[DType.uint64](p.y),8)
                    self.b64.put(stream,bitcast[DType.uint64](p.width),8)
                    self.vertex += 1
                    self.last_points += 1
                if self.vertex<rows:
                    return False
                self.vertex = 0
                self.mark_open = False
                self.scan += 1
                self.last_marks += 1
            if self.phase == DrawingSvgPhase.PROJECTION and self.last_points<max_points and self.last_marks<max_marks:
                var done = self.projection.advance(stream,studio,max_points-self.last_points,max_marks-self.last_marks)
                self.last_points += self.projection.vectors.last_points
                self.last_marks += self.projection.vectors.last_marks
                if done:
                    self.phase = DrawingSvgPhase.DONE
                    return True
            return False
        except error:
            self.phase = DrawingSvgPhase.FAILED
            stream.state = SvgStreamState.FAILED
            raise error


trait DrawingSvgSource(Movable, Deinitable):
    """Synchronous bounded host read: positive short reads, zero EOF; no retain."""
    def read(mut self, data: Span[UInt8, MutAnyOrigin]) raises -> Int:
        ...


struct _Reader[R: DrawingSvgSource](Movable):
    var source: Self.R
    var buffer: List[UInt8]
    var position: Int
    var count: Int
    var received: Int
    var max_bytes: Int

    def __init__(out self, var source: Self.R, limits: DrawingSvgLimits):
        self.source = source^
        self.buffer = List[UInt8](length=limits.read_chunk_bytes,fill=0)
        self.position = 0
        self.count = 0
        self.received = 0
        self.max_bytes = limits.max_file_bytes

    def refill(mut self) raises -> Bool:
        var n = self.source.read(Span[UInt8, MutAnyOrigin](unsafe_ptr=self.buffer.unsafe_ptr().unsafe_origin_cast[MutAnyOrigin](),length=len(self.buffer)))
        if n<0 or n>len(self.buffer):
            raise Error("Editable SVG source read failed")
        if n == 0:
            return False
        if n>self.max_bytes-self.received:
            raise Error("Editable SVG file cap")
        self.received += n
        self.count = n
        self.position = 0
        return True

    def next(mut self) raises -> Int:
        if self.position == self.count and not self.refill():
            return -1
        var result = Int(self.buffer[self.position])
        self.position += 1
        return result

    def expect(mut self, value: String) raises:
        for byte in value.as_bytes():
            if self.next() != Int(byte):
                raise Error("Noncanonical or truncated editable SVG")


struct _CompareSink[R: DrawingSvgSource](SvgByteSink):
    var reader: _Reader[Self.R]

    def __init__(out self, var source: Self.R, limits: DrawingSvgLimits):
        self.reader = _Reader[Self.R](source^,limits)

    def write(mut self, data: Span[UInt8, _]) raises -> Int:
        var offset = 0
        while offset < len(data):
            if self.reader.position == self.reader.count and not self.reader.refill():
                raise Error("Editable SVG projection changed")
            var start = self.reader.position
            var n = min(self.reader.count-start,len(data)-offset)
            if self.reader.buffer[start:start+n] != data[offset:offset+n]:
                raise Error("Editable SVG projection changed")
            self.reader.position += n
            offset += n
        return len(data)


struct DrawingSvgDocument(Movable):
    var studio: Studio
    var width: Float64
    var height: Float64

    def __init__(out self):
        self.studio = Studio()
        self.width = 0
        self.height = 0


struct DrawingSvgDecoder[R: DrawingSvgSource](Movable):
    var limits: DrawingSvgLimits
    var phase: DrawingSvgPhase
    var _document: DrawingSvgDocument
    var verifier: SvgStream[_CompareSink[Self.R]]
    var projection: PlainSvgProjection
    var digits: List[UInt8]
    var raw: List[UInt8]
    var raw_count: Int
    var raw_index: Int
    var column: Int
    var padded: Bool
    var consumed: Int
    var checksum: UInt64
    var boundaries: BoundaryFrames
    var images: PlaneReader
    var expected_bytes: Int
    var expected_marks: Int
    var expected_points: Int
    var marks_read: Int
    var points_read: Int
    var mark_layer: Int
    var mark_color: UInt32
    var mark_outline: UInt32
    var mark_stops: Int
    var mark_end: UInt32
    var mark_fades: UInt64
    var mark_kind: Int
    var mark_even_odd: Bool
    var mark_points: Int
    var offset_x: Float64
    var offset_y: Float64
    var points: List[InkVertex]
    var last_points: Int
    var last_marks: Int

    def __init__(out self, var source: Self.R, limits: DrawingSvgLimits = DrawingSvgLimits()) raises:
        if not limits.valid():
            raise Error("Invalid editable SVG decoder limits")
        self.limits = limits
        self.phase = DrawingSvgPhase.PREFLIGHT
        self._document = DrawingSvgDocument()
        self.verifier = SvgStream[_CompareSink[Self.R]](_CompareSink[Self.R](source^,limits),
            max_bytes=limits.max_file_bytes,exact=True,compact_integrals=True)
        self.projection = PlainSvgProjection(1,1)
        self.digits = List[UInt8](length=256,fill=255)
        for i in range(64):
            self.digits[Int(_ALPHABET.as_bytes()[i])] = UInt8(i)
        self.raw = List[UInt8](length=57,fill=0)
        self.raw_count = 0
        self.raw_index = 0
        self.column = 0
        self.padded = False
        self.consumed = 0
        self.checksum = _CHECKSUM_SEED
        self.boundaries = BoundaryFrames()
        self.images = PlaneReader()
        self.expected_bytes = 0
        self.expected_marks = 0
        self.expected_points = 0
        self.marks_read = 0
        self.points_read = 0
        self.mark_layer = 0
        self.mark_color = 0
        self.mark_outline = 0
        self.mark_stops = 0
        self.mark_end = 0
        self.mark_fades = 0
        self.mark_kind = 0
        self.mark_even_odd = False
        self.mark_points = 0
        self.offset_x = 0
        self.offset_y = 0
        self.points = List[InkVertex]()
        self.last_points = 0
        self.last_marks = 0

    def _unpack(mut self) raises:
        if self.padded:
            raise Error("Truncated padded editable metadata")
        ref reader = self.verifier.sink.reader
        if self.column == 76:
            reader.expect("\n")
            self.column = 0
        self.raw_index = 0
        # Decode whole, unpadded lines already in the input buffer. Stay
        # within the declared model and leave checksum work to the consumer.
        if (self.column == 0 and self.expected_bytes-self.consumed >= 57
                and reader.count-reader.position >= 76):
            var line = reader.buffer[reader.position:reader.position+76]
            var invalid: UInt8 = 0
            for i in range(19):
                var a = self.digits[Int(line[4*i])]
                var b = self.digits[Int(line[4*i+1])]
                var c = self.digits[Int(line[4*i+2])]
                var d = self.digits[Int(line[4*i+3])]
                invalid |= a|b|c|d
                self.raw[3*i] = (a<<2)|(b>>4)
                self.raw[3*i+1] = (b<<4)|(c>>2)
                self.raw[3*i+2] = (c<<6)|d
            if invalid >= 64:
                raise Error("Invalid editable base64 line")
            reader.position += 76
            self.column = 76
            self.raw_count = 57
            return
        # Header, split lines and the final (possibly padded) quartet.
        var a = self._digit()
        var b = self._digit()
        var c = self._digit()
        var d = self._digit()
        if a<0 or b<0 or c<0 and d>=0 or c<0 and (b&15) != 0 or d<0 and c>=0 and (c&3) != 0:
            raise Error("Invalid editable base64 padding")
        self.raw_count = 1 if c<0 else (2 if d<0 else 3)
        self.padded = self.raw_count<3
        self.raw[0] = UInt8((a<<2)|(b>>4))
        self.raw[1] = UInt8(((b&15)<<4)|(max(0,c)>>2))
        self.raw[2] = UInt8(((max(0,c)&3)<<6)|max(0,d))

    def _digit(mut self) raises -> Int:
        var c = self.verifier.sink.reader.next()
        self.column += 1
        if c == 61:
            return -1
        if c<0 or self.digits[c]>=64:
            raise Error("Invalid editable base64")
        return Int(self.digits[c])

    @always_inline
    def _byte(mut self) raises -> UInt8:
        if self.raw_index == self.raw_count:
            self._unpack()
        var result = self.raw[self.raw_index]
        self.raw_index += 1
        self.consumed += 1
        self.checksum = (self.checksum^UInt64(result))*_CHECKSUM_PRIME
        if self.consumed>self.limits.max_archive_bytes:
            raise Error("Editable model payload cap")
        return result

    def _u(mut self, count: Int) raises -> UInt64:
        var result: UInt64 = 0
        for i in range(count):
            result |= UInt64(self._byte())<<UInt64(8*i)
        return result

    def _float(mut self) raises -> Float64:
        return bitcast[DType.float64](self._u(8))

    def _header(mut self) raises:
        var root = List[UInt8](capacity=256)
        while True:
            var c = self.verifier.sink.reader.next()
            if c<0 or len(root)>=256:
                raise Error("Invalid editable SVG root header")
            root.append(UInt8(c))
            if c == 10:
                break
        self.verifier.sink.reader.expect(_OPEN)
        if self._u(8) != _MAGIC or self._u(4) != 1:
            raise Error("Unsupported editable SVG model")
        var features = self._u(4)
        if features > (_ORDERED_LAYERS | _CLIPPED_LAYERS | _BLENDED_LAYERS | _PIXEL_LAYERS):
            raise Error("Unsupported editable SVG features")
        var width = self._float()
        var height = self._float()
        var layers = self._u(4)
        var current = self._u(4)
        var marks = self._u(8)
        var points = self._u(8)
        var size = self._u(8)
        if (not _page_valid(width,height) or layers<1 or layers>UInt64(self.limits.max_layers)
                or current>=layers or marks>UInt64(self.limits.max_marks)
                or points>UInt64(self.limits.max_archive_bytes//24) or marks>points
                or size>UInt64(self.limits.max_archive_bytes) or size < 72+layers*16+marks*64+points*24):
            raise Error("Invalid editable SVG model counts or page")
        if String(from_utf8_lossy=Span(root)) != _root(width,height):
            raise Error("Editable SVG root page changed")
        self.expected_marks = Int(marks)
        self.expected_points = Int(points)
        self.expected_bytes = Int(size)
        self._document.width = width
        self._document.height = height
        self._document.studio.layers.clear()
        self._document.studio.current_layer = Int(current)
        var blended = False
        for i in range(Int(layers)):
            if self._u(4) != _LAYER or self._u(4) != UInt64(i):
                raise Error("Invalid editable layer frame")
            var flags = self._u(4)
            var opacity = self._u(4)
            var mode = BlendMode(Int(opacity >> 8))
            opacity &= 255
            if not mode.valid():
                raise Error("Invalid editable blend mode")
            if mode != BlendMode.NORMAL:
                blended = True
            var frame = Int(flags >> 8)
            if frame and not 32 <= frame <= _MAX_CLIP_FRAME:
                raise Error("Invalid editable clipping frame")
            self.boundaries.add(frame)
            flags &= 255
            if features & _ORDERED_LAYERS:
                if flags > 255:
                    raise Error("Invalid editable layer order")
                self._document.studio.order.ids[i] = UInt8(flags >> 2)
                flags &= 3
            if flags>3 or opacity<1 or opacity>100:
                raise Error("Invalid editable layer style")
            var layer = Layer(LayerStyle(flags&1 != 0,flags&2 != 0,Int(opacity),mode))
            layer.visibility = PaintVisibility(0)
            self._document.studio.layers.append(layer^)
        if blended != Bool(features & _BLENDED_LAYERS):
            raise Error("Invalid editable blending feature")
        self._document.studio.order.validate(Int(layers))
        if Bool(features & _CLIPPED_LAYERS) != (self.boundaries.total > 0):
            raise Error("Invalid editable clipping table")
        var fixed = 72+layers*16+marks*64+points*24+UInt64(self.boundaries.total)
        if features & _PIXEL_LAYERS:
            var table = List[UInt8]()
            table.append(self._byte())
            table.append(self._byte())
            var header = header_size(table[0])
            for _ in range(2,header):
                table.append(self._byte())
            var length = table_size(table,0)
            for _ in range(header,length):
                table.append(self._byte())
            self.images.begin(self._document.studio,table,self.boundaries.sizes,Int(size)-Int(fixed)-length)
        elif size != fixed:
            raise Error("Invalid editable model size")
        self.projection = PlainSvgProjection(width,height)
        if features & _ORDERED_LAYERS and not self._document.studio.order.changed(Int(layers)):
            raise Error("Redundant editable layer order")
        self.phase = DrawingSvgPhase.MODEL

    def _mark_header(mut self) raises:
        if self._u(4) != _MARK:
            raise Error("Invalid editable mark frame")
        var layer = self._u(4)
        self.mark_color = UInt32(self._u(4))
        var flags = self._u(4)
        var count = self._u(8)
        var dx = self._float()
        var dy = self._float()
        var outline = self._u(8)
        var end = self._u(8)
        self.mark_fades = self._u(8)
        var faded = Bool(flags & UInt64(STOP_ALPHA))
        flags &= ~UInt64(STOP_ALPHA)
        self.mark_stops = Int(flags >> STOP_COUNT_SHIFT)
        flags &= (1 << STOP_COUNT_SHIFT)-1
        self.mark_even_odd = (flags & UInt64(EVEN_ODD)) != 0
        if self.mark_even_odd:
            flags -= UInt64(EVEN_ODD)
            if flags < UInt64(OPEN_CURVE):
                raise Error("Unexpected fill rule on a freehand mark")
        var extra = UInt64(3 if flags == UInt64(RADIAL_FILL) else (2 if flags == UInt64(LINEAR_FILL) else 0))
        if self.mark_stops > MAX_INTERIOR or (self.mark_stops and not extra):
            raise Error("Invalid editable gradient count")
        extra += UInt64(self.mark_stops)
        if (layer>=UInt64(len(self._document.studio.layers)) or self._document.studio.is_pixel(Int(layer))
                or flags>UInt64(RADIAL_FILL)
                or outline > 0xFFFFFFFF or (not extra and (outline != 0) != (flags == UInt64(BORDERED_FILL)))
                or end > 0xFFFFFFFF or (end != 0) != Bool(extra)
                or (flags>=UInt64(OPEN_CURVE) and (count<6+extra or count%3 != extra%3
                    or count>UInt64(3*MAX_PATH_KNOTS)+extra))
                or count<UInt64(3 if flags == 1 else 1) or count>UInt64(self.limits.max_points_per_mark)
                or count>UInt64(self.expected_points-self.points_read) or not _offset_valid(dx,dy)
                or faded != Bool(self.mark_fades) or (faded and not extra)):
            raise Error("Invalid editable mark counts/placement/flags")
        self.mark_layer = Int(layer)
        self.mark_outline = UInt32(outline)
        self.mark_end = UInt32(end)
        self.mark_kind = Int(flags)
        self.mark_points = Int(count)
        self.offset_x = dx
        self.offset_y = dy
        self.points = List[InkVertex](capacity=Int(count))

    def advance(mut self, max_points: Int = 256, max_marks: Int = 64) raises -> Bool:
        self.last_points = 0
        self.last_marks = 0
        try:
            if self.phase == DrawingSvgPhase.FAILED or self.phase == DrawingSvgPhase.TAKEN or max_points<1 or max_points>4096 or max_marks<1 or max_marks>4096:
                raise Error("Invalid editable SVG decoder state/budget")
            if self.phase == DrawingSvgPhase.DONE:
                return True
            if self.phase == DrawingSvgPhase.PREFLIGHT:
                self._header()
            while self.phase == DrawingSvgPhase.MODEL and self.last_marks<max_marks:
                if self.boundaries.layer < len(self.boundaries.sizes):
                    ref frames = self.boundaries
                    var size = frames.sizes[frames.layer]
                    if size:
                        if self.last_points == max_points:
                            return False
                        for _ in range(min(size-len(frames.data),_FRAME_STRIDE)):
                            frames.data.append(self._byte())
                        self.last_points += 1
                        if len(frames.data) < size:
                            continue
                        if bezier_frame_length(frames.data) != size:
                            raise Error("Trailing clipping data")
                        var clip = decode_bezier(frames.data,max_knots=MAX_CLIP_KNOTS)
                        validate_clip(clip)
                        self._document.studio.clip_knots += clip.count()
                        self._document.studio.layers[frames.layer].boundary = clip^
                        frames.data.clear()
                    frames.layer += 1
                    continue
                if self.images.pending():
                    if self.last_points == max_points:
                        return False
                    if not self.images.size:
                        var size = Int(self._u(4))
                        self.images.start(size)
                    var n = min(self.images.size-len(self.images.data),_FRAME_STRIDE*(max_points-self.last_points))
                    for _ in range(n):
                        var byte = self._byte()
                        self.images.data.append(byte)
                    self.last_points += (n+_FRAME_STRIDE-1)//_FRAME_STRIDE
                    if len(self.images.data) == self.images.size:
                        self.images.install(self._document.studio)
                    return False
                if self.marks_read == self.expected_marks:
                    var checksum = self.checksum
                    if self._u(8) != checksum:
                        raise Error("Editable SVG metadata checksum mismatch")
                    if (self.points_read != self.expected_points or self.consumed != self.expected_bytes
                            or self.raw_index != self.raw_count or self.padded != (self.expected_bytes%3 != 0)):
                        raise Error("Editable model length mismatch")
                    if self.column>0:
                        self.verifier.sink.reader.expect("\n")
                    self.verifier.sink.reader.expect(_CLOSE)
                    self.verifier.state = SvgStreamState.OPEN
                    self.phase = DrawingSvgPhase.PROJECTION
                    break
                if self.mark_points == 0:
                    self._mark_header()
                while len(self.points)<self.mark_points and self.last_points<max_points:
                    var p = InkVertex(self._float(),self._float(),self._float())
                    if not _point_valid(p):
                        raise Error("Invalid editable vertex")
                    self.points.append(p)
                    self.points_read += 1
                    self.last_points += 1
                if len(self.points)<self.mark_points:
                    return False
                var slot = len(self._document.studio.marks)
                if self.mark_kind >= OPEN_CURVE:
                    var ramp = Gradient()
                    if self.mark_kind >= LINEAR_FILL:
                        var disk = self.mark_kind == RADIAL_FILL
                        var stops = Interior()
                        for _ in range(self.mark_stops):
                            var point = self.points.pop()
                            if point.width != 1 or not (point.y > 0 and point.y <= 4294967295.0) or Float64(UInt32(point.y)) != point.y:
                                raise Error("Invalid editable gradient color")
                            stops.insert(0,point.x,UInt32(point.y))
                        var axis = InkVertex(0,0,1)
                        if disk:
                            axis = self.points.pop()
                            if axis.width != 1:
                                raise Error("Invalid radial axis")
                        var b = self.points.pop()
                        var a = self.points.pop()
                        if a.width != 1 or b.width != 1:
                            raise Error("Invalid editable gradient handles")
                        stops.fades = self.mark_fades
                        ramp = Gradient(self.mark_end,a.x,a.y,b.x,b.y,disk,axis.x,axis.y,stops)
                    var curve = _restore_curve(self.points, self.mark_kind == CLOSED_CURVE or self.mark_kind >= CLOSED_FILL)
                    curve.even_odd = self.mark_even_odd
                    self._document.studio.append_curve(curve^, self.mark_color, self.points[0].width,
                                                        self.mark_layer, False, self.mark_kind >= OPEN_FILL, self.mark_outline,ramp)
                else:
                    var mark = Mark(self.points^,self.mark_color,self.mark_layer,self.mark_kind == 1)
                    self._document.studio.layers[self.mark_layer].slots.append(slot)
                    self._document.studio.marks.append(mark^)
                self.points = List[InkVertex]()
                if bitcast[DType.uint64](self.offset_x) != 0 or bitcast[DType.uint64](self.offset_y) != 0:
                    self._document.studio.marks[slot].placement = Int32(len(self._document.studio.placements))
                    self._document.studio.placements.append(Placement(Int32(slot),-1,Translation(self.offset_x,self.offset_y)))
                self.marks_read += 1
                self.mark_points = 0
                self.last_marks += 1
            if self.phase == DrawingSvgPhase.PROJECTION and self.last_points<max_points and self.last_marks<max_marks:
                var done = self.projection.advance(self.verifier,self._document.studio,max_points-self.last_points,max_marks-self.last_marks)
                self.last_points += self.projection.vectors.last_points
                self.last_marks += self.projection.vectors.last_marks
                if done:
                    if self.verifier.sink.reader.next() != -1:
                        raise Error("Editable SVG trailing data")
                    self.phase = DrawingSvgPhase.DONE
                    return True
            return False
        except error:
            self.phase = DrawingSvgPhase.FAILED
            self._document = DrawingSvgDocument()
            self.points = List[InkVertex]()
            raise error

    def take(mut self) raises -> DrawingSvgDocument:
        if self.phase != DrawingSvgPhase.DONE:
            raise Error("Editable SVG was not verified")
        var result = self._document^
        self._document = DrawingSvgDocument()
        self.phase = DrawingSvgPhase.TAKEN
        return result^
