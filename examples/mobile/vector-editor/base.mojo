"""A history-free journal prefix for imported drawings.

The ordinary page header stays first, followed by a manifest, any pixel
blocks, then vector blocks. Subsequent commands can only undo new changes.
"""
from std.collections import Optional
from moxi_vector.saved_selections import SELECTION_SLOTS
from moxi.pixel_mask import LayerMask
from moxi_vector.mask_runs import MaskWriter
import pixel_wire
from moxi.zip_reader import has_zip_signature
from moxi_vector.openraster import read_openraster
from moxi_vector.drawing_svg import DrawingSvgDocument
from moxi.image_reader import ImageSource, read_image
from moxi_vector.pixel_table import WITH_ORIGINS, WITH_MASKS, WITH_SELECTIONS, MaskQueue, append_table, table_size, install_table
import ink_wire
import paint_wire
from moxi_vector.ink import InkVertex
from moxi_vector.gradient import Gradient
from moxi import host_documents as docs
from std.memory import bitcast
from moxi_vector.wire import append_unsigned as _put, append_float64 as _put_float, read_unsigned as _unsigned, read_float64 as _float
from moxi_vector.archive import ArchiveLimits, MARK_HEADER_BYTES, VERTEX_BYTES, encode_archive, validate_mark_frame, decode_mark_at
from moxi.compositing import BlendMode
from moxi_vector.studio import Studio, Mark, Layer, LayerStyle, LayerOrder, Translation, Placement, MAX_LAYERS, MAX_DRAWING_MARKS
from moxi_vector.drawing_svg import DrawingSvgDecoder, DrawingSvgSource

from moxi_vector.bezier import BezierPath, encode_bezier, decode_bezier, bezier_frame_length, bezier_frame_bytes
from moxi_vector.studio import MAX_CLIP_KNOTS, validate_clip
from moxi_vector.studio import MAX_PATH_KNOTS

comptime PEN = UInt8(10)
comptime PEN_HEADER = 31
comptime PEN_BOTH = UInt8(2)
comptime PEN_GRADIENT = UInt8(3)
comptime PEN_RADIAL = UInt8(4)
comptime PEN_LINEAR_STOPS = UInt8(5)
comptime PEN_RADIAL_STOPS = UInt8(6)
comptime ORDER_FLAG = UInt8(128)
comptime BLENDED_MANIFEST = UInt8(65)
comptime CLIPPED_MANIFEST = UInt8(55)
comptime MASK_BLOCK = UInt8(95)
comptime MASK_BATCH = 16
comptime MIXED_MANIFEST = UInt8(87)
comptime MANIFEST = UInt8(8)
comptime BLOCK = UInt8(9)
comptime PACKED_BLOCK = UInt8(82)
comptime AT_ORIGIN = UInt8(0)
comptime TRANSLATED = UInt8(1)
comptime BLOCK_MARKS = 256
comptime BLOCK_TARGET = 256*1024
comptime BLOCK_HEADER = 3
comptime PLACEMENT_BYTES = 24
comptime MAX_MARKS = MAX_DRAWING_MARKS
comptime MAX_PAGE = 100000
comptime MAX_RECORD_BYTES = ink_wire.MAX_RECORD_BYTES
comptime COPY_SCAN = 2048
comptime CHECK_RECORDS = -3
comptime WRITE_PAGE = -2
comptime WRITE_MANIFEST = -1
comptime MAX_COPY_POINTS = (MAX_RECORD_BYTES-BLOCK_HEADER-PLACEMENT_BYTES-MARK_HEADER_BYTES)//VERTEX_BYTES


struct DrawingReader(DrawingSvgSource, ImageSource):
    var context: docs.DocumentTransfer
    var prefix: List[UInt8]
    var at: Int

    def __init__(out self, context: docs.DocumentTransfer):
        self.context = context
        self.prefix = List[UInt8]()
        self.at = 0

    def probe_archive(mut self) raises -> Bool:
        # Transfers are forward only. Replay the signature for either codec.
        self.prefix = List[UInt8](length=4,fill=0)
        var used = 0
        while used < len(self.prefix):
            var n = self.context.read(Span(self.prefix)[used:])
            if not n:
                raise Error("Truncated drawing")
            used += n
        return has_zip_signature(Span(self.prefix))

    def read(mut self, data: Span[UInt8, MutAnyOrigin]) raises -> Int:
        if self.at < len(self.prefix):
            var n = min(len(data),len(self.prefix)-self.at)
            for i in range(n):
                data[i] = self.prefix[self.at+i]
            self.at += n
            return n
        return self.context.read(data)


def pen_payload_bytes(path: BezierPath, outline: UInt32 = 0, gradient: Bool = False, radial: Bool = False, stops: Int = 0, fades: Bool = False) raises -> Int:
    var size = PEN_HEADER+bezier_frame_bytes(path)+(4+paint_wire.ramp_bytes(radial,stops,fades) if gradient else (4 if outline else 0))
    return size+(11-size%8)%8


def pen_record(studio: Studio, slot: Int) raises -> List[UInt8]:
    # The header carries style and exact placement. The inner path owns its
    # version, length and checksum. Its size need not align to a vertex.
    ref mark = studio.marks[slot]
    var body = encode_bezier(studio.curves[Int(mark.curve)])
    var outline = studio.curve_info[Int(mark.curve)].outline
    var ramp = studio.gradients.get(Int(mark.curve))
    var extra = 4+paint_wire.stored_bytes(ramp) if ramp.end else (4 if outline else 0)
    var result = List[UInt8](capacity=PEN_HEADER+len(body)+7+extra)
    result.append(PEN)
    result.append(UInt8(mark.layer))
    if ramp.stops.needs_table():
        result.append(PEN_RADIAL_STOPS if ramp.radial else PEN_LINEAR_STOPS)
    else:
        result.append(PEN_RADIAL if ramp.radial else PEN_GRADIENT if ramp.end else (PEN_BOTH if outline else UInt8(mark.filled)))
    _put(result, UInt64(mark.color), 4)
    _put_float(result, studio.curve_info[Int(mark.curve)].width)
    var offset = studio.offset(slot)
    _put_float(result, offset.x)
    _put_float(result, offset.y)
    if outline or ramp.end:
        _put(result,UInt64(outline),4)
    if ramp.end:
        paint_wire.put_ramp(result,ramp)
    result.extend(body^)
    while len(result)%8 != 3:
        result.append(0)
    return result^


def read_pen(mut studio: Studio, data: List[UInt8], record: Bool) raises:
    if len(data)%8 != 3 or len(data)<PEN_HEADER or data[0] != PEN or data[2] > PEN_RADIAL_STOPS:
        raise Error("Invalid pen record")
    var layer = Int(data[1])
    var color = UInt32(_unsigned(data, 3, 4))
    var width = _float(data, 7)
    var dx = _float(data, 15)
    var dy = _float(data, 23)
    var header = PEN_HEADER
    var outline = UInt32(0)
    var ramp = Gradient()
    if data[2] >= PEN_BOTH:
        if len(data) < header+4:
            raise Error("Incomplete border paint")
        outline = UInt32(_unsigned(data,header,4))
        if data[2] == PEN_BOTH and not outline:
            raise Error("Missing border paint")
        header += 4
    if data[2] >= PEN_GRADIENT:
        ramp = paint_wire.read_ramp(data,header,data[2] == PEN_RADIAL or data[2] == PEN_RADIAL_STOPS,
                                    data[2] >= PEN_LINEAR_STOPS)
        header += paint_wire.stored_bytes(ramp)
    var end = header + bezier_frame_length(data, header)
    if (not (abs(dx)<=1e10 and abs(dy)<=1e10) or end > len(data) or len(data)-end > 7
            or (record and (not studio.editable(layer) or dx != 0 or dy != 0))):
        raise Error("Invalid pen destination or size")
    for i in range(end, len(data)):
        if data[i]:
            raise Error("Invalid pen padding")
    var path = decode_bezier(data, header, max_knots=MAX_PATH_KNOTS)
    var slot = len(studio.marks)
    studio.append_curve(path^, color, width, layer, record, data[2] != 0, outline,ramp)
    if record:
        studio.current_layer = layer
    if bitcast[DType.uint64](dx) or bitcast[DType.uint64](dy):
        studio.marks[slot].placement = Int32(len(studio.placements))
        studio.placements.append(Placement(Int32(slot), -1, Translation(dx, dy)))
        studio.refresh_bounds(slot)


def stage_image(context: docs.DocumentTransfer) raises:
    # Decode and validate through EOF before publishing even a page header.
    var studio = Studio()
    var image = read_image(DrawingReader(context),studio.pixel_budget)
    var width = image.width
    var height = image.height
    studio.place_pixels(image^)
    var copy = CopyCursor()
    while not copy.advance(studio,Float64(width),Float64(height),context):
        pass


def _editable(context: docs.DocumentTransfer) raises -> DrawingSvgDocument:
    var input = DrawingReader(context)
    if input.probe_archive():
        return read_openraster(input^)
    var decoder = DrawingSvgDecoder[DrawingReader](input^)
    while not decoder.advance(4096, 4096):
        pass
    return decoder.take()


def stage(context: docs.DocumentTransfer) raises:
    # Called on the library worker. Never borrow the displayed application's state.
    var drawing = _editable(context)
    if not (drawing.width >= 1 and drawing.width <= MAX_PAGE and drawing.height >= 1 and drawing.height <= MAX_PAGE
            and Float64(Float32(drawing.width)) == drawing.width
            and Float64(Float32(drawing.height)) == drawing.height):
        raise Error("Unsupported page dimensions")
    var copy = CopyCursor()
    while not copy.advance(drawing.studio, drawing.width, drawing.height, context):
        pass


def manifest(studio: Studio) raises -> List[UInt8]:
    if not studio.has_pixels():
        return _layers(studio)
    var prefix = List[UInt8]()
    prefix.append(MIXED_MANIFEST)
    append_table(prefix,studio)
    prefix.extend(_layers(studio))
    return prefix^


def _layers(studio: Studio) raises -> List[UInt8]:
    var header = List[UInt8]()
    header.append(MANIFEST)
    var ordered = studio.order.changed(len(studio.layers))
    header.append(UInt8(len(studio.layers)) | (ORDER_FLAG if ordered else UInt8(0)))
    header.append(UInt8(studio.current_layer))
    _put(header, UInt64(len(studio.marks)-studio.hidden_count), 4)
    var blended = False
    for layer_index in range(len(studio.layers)):
        ref layer = studio.layers[layer_index]
        var flags = UInt8(layer.style.visible) | (UInt8(layer.style.locked) << 1)
        if ordered:
            flags |= studio.order.ids[layer_index] << 2
        header.append(flags)
        header.append(UInt8(layer.style.opacity))
        if layer.style.mode != BlendMode.NORMAL:
            blended = True
    if blended:
        header[0] = BLENDED_MANIFEST
        for i in range(len(studio.layers)):
            header.append(UInt8(studio.layers[i].style.mode.value))
    for i in range(len(studio.layers)):
        ref path = studio.layers[i].boundary
        if path.count():
            if not blended:
                header[0] = CLIPPED_MANIFEST
            header.append(UInt8(i))
            var frame = encode_bezier(path)
            for byte in frame:
                header.append(byte)
    return header^


struct CopyCursor(Movable):
    """Emit at most one journal record per call on the model's owning thread."""
    var slot: Int
    var revision: UInt64
    var layer: Int
    var checked: Int
    var mask: Optional[MaskWriter]
    var plane_layer: Int
    var keys: List[Int]
    var tile: Int

    def __init__(out self):
        self.slot = CHECK_RECORDS
        self.revision = 0
        self.layer = 0
        self.checked = 0
        self.mask = None
        self.plane_layer = 0
        self.keys = List[Int]()
        self.tile = 0

    def pending_pixels(self, studio: Studio) -> Bool:
        return self.plane_layer < len(studio.layers)+(SELECTION_SLOTS if studio.selections.count else 0)

    def _mask_block(mut self, version: UInt8) raises -> List[UInt8]:
        ref writer = self.mask.value()
        var count = min(MASK_BATCH,len(writer.keys)-writer.index)
        var block: List[UInt8] = [MASK_BLOCK,version,UInt8(self.plane_layer),UInt8(count)]
        for _ in range(count):
            writer.write(block,MAX_RECORD_BYTES)
        return block^

    def next_pixels(mut self, studio: Studio) raises -> List[UInt8]:
        while self.pending_pixels(studio):
            var layer = self.plane_layer
            if layer >= len(studio.layers):
                if not self.mask:
                    var saved = studio.selections.get(layer-len(studio.layers))
                    if saved.tiles():
                        self.mask = Optional(MaskWriter(LayerMask(saved)))
                if self.mask and self.mask.value().pending():
                    return self._mask_block(WITH_SELECTIONS)
            elif studio.is_pixel(layer):
                ref plane = studio.planes[studio.layers[layer].plane]
                if not self.tile and not self.mask:
                    self.keys = plane.stored_keys()
                    if plane.mask.channel.tiles():
                        self.mask = Optional(MaskWriter(plane.mask))
                if self.mask and self.mask.value().pending():
                    return self._mask_block(WITH_MASKS)
                if self.tile < len(self.keys):
                    var data = pixel_wire.snapshot(plane,layer,self.keys,self.tile)
                    self.tile += pixel_wire.TILES_PER_BLOCK
                    return data^
            self.mask = None
            self.tile = 0
            self.plane_layer += 1
        self.keys = List[Int]()
        return List[UInt8]()

    def advance(mut self, studio: Studio, width: Float64, height: Float64, context: docs.DocumentTransfer) raises -> Bool:
        if studio.pixel_target >= 0:
            raise Error("Finish pixel editing before copying")
        # Check frame eligibility in bounded mark bursts before creating a file
        # prefix or allocating a giant payload. This does not change wire bytes.
        if self.slot == CHECK_RECORDS:
            if not self.checked:
                self.revision = studio.revision
                self.layer = studio.current_layer
            if studio.revision != self.revision or studio.current_layer != self.layer:
                raise Error("Drawing changed during copy")
            var stop = min(len(studio.marks),self.checked+COPY_SCAN)
            while self.checked < stop:
                ref mark = studio.marks[self.checked]
                if not mark.hidden and mark.curve < 0 and len(mark.points) > MAX_COPY_POINTS:
                    raise Error("A stroke exceeds the history-free copy record limit")
                self.checked += 1
            if self.checked < len(studio.marks):
                return False
            self.slot = WRITE_PAGE
        if self.slot == WRITE_PAGE:
            context.write(encode_archive(Studio(), width, height))
            self.slot = WRITE_MANIFEST
            return False
        if studio.revision != self.revision or studio.current_layer != self.layer:
            raise Error("Drawing changed during copy")
        if self.slot == WRITE_MANIFEST:
            context.write(manifest(studio))
            self.slot = 0
            return not len(studio.marks) and not studio.has_pixels()

        if studio.has_pixels() and self.pending_pixels(studio):
            var block = self.next_pixels(studio)
            if len(block):
                context.write(block)
                return False
        if not len(studio.marks):
            return True
        var data = self.next_block(studio)
        if len(data):
            context.write(data)
        return self.slot == len(studio.marks)

    def next_block(mut self, studio: Studio) raises -> List[UInt8]:
        # Skip erased slots but retain artwork on hidden and locked layers.
        var stop = min(len(studio.marks), self.slot+COPY_SCAN)
        var data = List[UInt8](length=BLOCK_HEADER, fill=0)
        var count = 0
        while self.slot < stop and count < BLOCK_MARKS:
            ref mark = studio.marks[self.slot]
            if mark.hidden:
                self.slot += 1
                continue
            if mark.curve >= 0:
                if not count:
                    var path = pen_record(studio, self.slot)
                    self.slot += 1
                    return path^
                break
            # Don't scan a giant outline twice at a block boundary. Even
            # the smallest layout must store two coordinates per vertex.
            if count and len(data)+1+ink_wire.size(len(mark.points),ink_wire.OPTIONS) > BLOCK_TARGET:
                break
            var offset = studio.offset(self.slot)
            var moved = ink_wire._bits(offset.x) != 0 or ink_wire._bits(offset.y) != 0
            if not (abs(offset.x) <= 1e10 and abs(offset.y) <= 1e10):
                raise Error("Invalid placement")
            var flags = ink_wire._measure(mark.points,mark.filled,MAX_COPY_POINTS,standalone=False)
            var size = 1+(16 if moved else 0)+ink_wire.size(len(mark.points),flags)
            if count and len(data)+size > BLOCK_TARGET:
                break
            if not count:
                data.reserve(BLOCK_HEADER+size)
            data.append(TRANSLATED if moved else AT_ORIGIN)
            if moved:
                _put_float(data, offset.x)
                _put_float(data, offset.y)
            ink_wire._append(data,mark.points,mark.layer,mark.color,flags)
            count += 1
            self.slot += 1
        if count:
            data[0] = PACKED_BLOCK
            data[1] = UInt8(count & 255)
            data[2] = UInt8(count >> 8)
        else:
            data.clear()
        return data^


def read_manifest(mut studio: Studio, data: List[UInt8]) raises -> Int:
    if len(data) < 9 or (data[0] != MANIFEST and data[0] != CLIPPED_MANIFEST and data[0] != BLENDED_MANIFEST):
        raise Error("Invalid manifest header")
    var order = LayerOrder()
    var ordered = (data[1] & ORDER_FLAG) != 0
    var layers = Int(data[1] & ~ORDER_FLAG)
    var count = Int(_unsigned(data, 3, 4))
    if (not 1 <= layers <= MAX_LAYERS or Int(data[2]) >= layers or count > MAX_MARKS
            or len(data) < 7+2*layers or (data[0] == MANIFEST and len(data) != 7+2*layers)
            or (data[0] == CLIPPED_MANIFEST and len(data) == 7+2*layers)
            or (data[0] == BLENDED_MANIFEST and len(data) < 7+3*layers)):
        raise Error("Invalid drawing manifest")
    var loaded = List[Layer]()
    for start in range(7, 7+2*layers, 2):
        var flags = data[start]
        var opacity = Int(data[start+1])
        if ordered:
            order.ids[len(loaded)] = flags >> 2
            flags &= 3
        if flags > 3 or not 1 <= opacity <= 100:
            raise Error("Invalid drawing layer")
        loaded.append(Layer(LayerStyle(flags & 1 != 0, flags & 2 != 0, opacity)))
    order.validate(layers)
    if ordered and not order.changed(layers):
        raise Error("Redundant layer order")
    var cursor = 7+2*layers
    if data[0] == BLENDED_MANIFEST:
        var blended = False
        for i in range(layers):
            var mode = BlendMode(Int(data[cursor+i]))
            if not mode.valid():
                raise Error("Invalid drawing blend mode")
            loaded[i].style.mode = mode
            if mode != BlendMode.NORMAL:
                blended = True
        if not blended:
            raise Error("Redundant blend modes")
        cursor += layers
    var previous = -1
    var knots = 0
    while cursor < len(data):
        var id = Int(data[cursor])
        cursor += 1
        if not previous < id < layers:
            raise Error("Invalid clipping layer")
        previous = id
        var boundary = decode_bezier(data,cursor,max_knots=MAX_CLIP_KNOTS)
        validate_clip(boundary)
        cursor += bezier_frame_length(data,cursor)
        knots += boundary.count()
        loaded[id].boundary = boundary^
    studio.clip_knots = knots
    studio.order = order
    studio.layers = loaded^
    studio.current_layer = Int(data[2])
    return count


struct PixelPrefix(Movable):
    """The layer table declares exactly how many tiles precede vector blocks."""
    var masks: MaskQueue
    var counts: List[Int]
    var layer: Int

    def __init__(out self):
        self.masks = MaskQueue()
        self.counts = List[Int]()
        self.layer = 0

    def pending(self) -> Bool:
        return self.layer < len(self.counts)

    def _skip_empty(mut self):
        while self.pending() and not self.counts[self.layer] and not self.masks.pending(self.layer):
            self.layer += 1

    def begin(mut self, mut studio: Studio, data: List[UInt8]) raises -> Int:
        if (len(data) < 3 or data[0] != MIXED_MANIFEST
                or studio.revision or len(studio.marks) or studio.has_pixels()):
            raise Error("Invalid mixed drawing prefix")
        var n = Int(data[2])
        var start = 1+table_size(data,1)
        if start >= len(data):
            raise Error("Invalid pixel layer table")
        var layers = List[UInt8](capacity=len(data)-start)
        for i in range(start,len(data)):
            layers.append(data[i])
        var staged = Studio()
        staged.pixel_budget = studio.pixel_budget
        var marks = read_manifest(staged,layers)
        var masks = MaskQueue()
        var counts = install_table(staged,data,1,masks)
        self.masks = masks^
        swap(studio.layers,staged.layers)
        swap(studio.planes,staged.planes)
        swap(studio.selections,staged.selections)
        studio.pixel_count = n
        studio.order = staged.order
        studio.current_layer = staged.current_layer
        studio.clip_knots = staged.clip_knots
        self.counts = counts^
        self.layer = 0
        self._skip_empty()
        return marks

    def read(mut self, mut studio: Studio, data: List[UInt8]) raises:
        if not self.pending():
            raise Error("Unexpected pixel block")
        if self.masks.pending(self.layer):
            var version = WITH_SELECTIONS if self.layer >= len(studio.layers) else WITH_MASKS
            if (not 4 <= len(data) <= MAX_RECORD_BYTES or data[0] != MASK_BLOCK
                    or data[1] != version or Int(data[2]) != self.layer
                    or not 1 <= Int(data[3]) <= MASK_BATCH):
                raise Error("Invalid layer mask block")
            self.masks.read(studio,self.layer,data,4,Int(data[3]))
            self._skip_empty()
            return
        var plane = studio.layers[self.layer].plane
        var left = pixel_wire.load_snapshot(studio.planes[plane],self.layer,self.counts[self.layer],data)
        self.counts[self.layer] = left
        self._skip_empty()


def _read_packed(mut studio: Studio, data: List[UInt8], remaining: Int) raises -> Int:
    if not BLOCK_HEADER <= len(data) <= MAX_RECORD_BYTES:
        raise Error("Invalid compact block header")
    var count = Int(_unsigned(data,1,2))
    if (not 1 <= count <= min(BLOCK_MARKS,remaining,MAX_MARKS-len(studio.marks))
            or (count > 1 and len(data) > BLOCK_TARGET)):
        raise Error("Invalid compact block size")
    # Stage one bounded block. A bad last member must not publish a prefix.
    var staged = List[Mark](capacity=count)
    var offsets = List[Translation](capacity=count)
    var pos = BLOCK_HEADER
    for _ in range(count):
        if pos >= len(data) or data[pos] > TRANSLATED:
            raise Error("Invalid placement flag")
        var moved = data[pos] == TRANSLATED
        pos += 1
        var offset = Translation(0,0)
        if moved:
            if len(data)-pos < 16:
                raise Error("Missing placement")
            offset = Translation(_float(data,pos),_float(data,pos+8))
            if not (abs(offset.x) <= 1e10 and abs(offset.y) <= 1e10):
                raise Error("Invalid placement")
            pos += 16
        var mark = ink_wire._read(data,pos,MAX_COPY_POINTS,standalone=False)
        if mark.layer >= len(studio.layers) or studio.is_pixel(mark.layer):
            raise Error("Missing mark layer")
        staged.append(mark^)
        offsets.append(offset)
    if pos != len(data):
        raise Error("Unexpected trailing drawing data")
    for i in range(count):
        var mark = Mark(List[InkVertex](),0)
        swap(mark,staged[i])
        var slot = len(studio.marks)
        var offset = offsets[i]
        studio._index_append(mark)
        studio.marks.append(mark^)
        if ink_wire._bits(offset.x) or ink_wire._bits(offset.y):
            studio.marks[slot].placement = Int32(len(studio.placements))
            studio.placements.append(Placement(Int32(slot),-1,offset))
            studio.refresh_bounds(slot)
    return remaining-count


def read_block(mut studio: Studio, data: List[UInt8], remaining: Int) raises -> Int:
    if len(data) and data[0] == PACKED_BLOCK:
        return _read_packed(studio,data,remaining)
    if len(data) and data[0] == PEN:
        read_pen(studio, data, False)
        return remaining-1
    if len(data) < BLOCK_HEADER or data[0] != BLOCK:
        raise Error("Missing drawing block")
    var count = Int(_unsigned(data, 1, 2))
    if not 1 <= count <= min(BLOCK_MARKS, remaining):
        raise Error("Invalid drawing block size")
    # Validate the entire record before changing any art. An invalid record may
    # leave a recoverable prefix, but never a partially applied command.
    var pos = BLOCK_HEADER
    for _ in range(count):
        if (pos+PLACEMENT_BYTES > len(data) or _unsigned(data, pos, 8) >= UInt64(len(studio.layers))
                or studio.is_pixel(Int(_unsigned(data,pos,8)))):
            raise Error("Missing mark layer")
        if not (abs(_float(data, pos+8)) <= 1e10 and abs(_float(data, pos+16)) <= 1e10):
            raise Error("Invalid placement")
        pos += PLACEMENT_BYTES
        var n = validate_mark_frame(data, pos, ArchiveLimits())
        pos += MARK_HEADER_BYTES
        for _ in range(n):
            if not (abs(_float(data, pos)) <= 1e12 and abs(_float(data, pos+8)) <= 1e12
                    and _float(data, pos+16) <= 1e6):
                raise Error("Mark outside supported range")
            pos += VERTEX_BYTES
    if pos != len(data):
        raise Error("Unexpected trailing drawing data")
    pos = BLOCK_HEADER
    for _ in range(count):
        var slot = len(studio.marks)
        var mark = decode_mark_at(data, pos+PLACEMENT_BYTES)
        mark.layer = Int(_unsigned(data, pos, 8))
        var dx = _float(data, pos+8)
        var dy = _float(data, pos+16)
        pos += PLACEMENT_BYTES+MARK_HEADER_BYTES+VERTEX_BYTES*len(mark.points)
        studio._index_append(mark)
        studio.marks.append(mark^)
        if bitcast[DType.uint64](dx) or bitcast[DType.uint64](dy):
            studio.marks[slot].placement = Int32(len(studio.placements))
            studio.placements.append(Placement(Int32(slot), -1, Translation(dx, dy)))
            studio.refresh_bounds(slot)
    return remaining-count
