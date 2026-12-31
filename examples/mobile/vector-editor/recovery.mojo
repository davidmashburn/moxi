"""A page header, then append-only completed marks and one-byte history commands."""
import base
import pixel_wire
import ink_wire
import symmetry_wire
import offset_wire
import corner_wire
import anchor_wire
import knife_wire
import selection_path_wire
import simplify_wire
import paint_wire
import transform_wire
import builder_wire
import boolean_wire
import contour_wire
import cut_wire
import trim_wire
import width_wire
import stack_wire
import arrange_wire
import path_wire
import color_wire
import replica
from moxi import host_documents as docs
from std.memory import OwnedPointer
from std.time import perf_counter_ns
from moxi_vector.archive import encode_archive, decode_archive, decode_mark
from moxi.compositing import BlendMode
from moxi_vector.studio import Studio, PointEdit, LayerStyle
from moxi_vector.ink import InkVertex
from moxi_vector.drawing_svg import DRAWING_SVG_MAX_MARK_POINTS
from moxi_vector.bezier import BezierKnot, BezierKind, BezierPath
from moxi_vector.studio import KnotEdit
from moxi_vector.wire import append_unsigned as _put, append_float64 as _put_float, read_unsigned as _unsigned, read_float64 as _float
from moxi_vector.archive import ARCHIVE_HEADER_BYTES, MARK_HEADER_BYTES, VERTEX_BYTES

# Synchronous admission has a separate domain from async recovery status.
comptime ADMITTED = docs.ADMITTED
comptime INVALID = docs.INVALID
comptime FILE_LIMIT = docs.FILE_LIMIT
comptime QUEUE_LIMIT = docs.QUEUE_LIMIT
comptime CAPACITY_WARNING = 8*1024*1024
comptime STYLE_BYTES = 4
comptime HISTORY_BYTES = 1
comptime READY = docs.READY
comptime WAITING = docs.WAITING
comptime READ_ONLY = docs.READ_ONLY
comptime FAILED = docs.FAILED
comptime NO_SPACE = docs.NO_SPACE
comptime SAVING = docs.SAVING
comptime UNDO_RECORD = UInt8(1)
comptime REDO_RECORD = UInt8(2)
comptime ERASE_RECORD = UInt8(3)
comptime POINT_RECORD = UInt8(4)
comptime POINT_BYTES = 33
comptime DRAW_INSIDE = UInt8(53)
comptime RELEASE_CLIP = UInt8(54)
comptime REORDER_LAYER = UInt8(49)
comptime REORDER_BYTES = 3
comptime LAYER_RECORD = UInt8(5)
comptime LAYER_MARK = UInt8(6)
comptime MOVE_RECORD = UInt8(7)
comptime MOVE_HEADER = 17
comptime KNOT_RECORD = UInt8(11)
comptime KNOT_BYTES = 58
comptime SPLIT_RECORD = UInt8(12)
comptime PRECISE_SPLIT = UInt8(19)
comptime PRECISE_BYTES = 17
comptime SPLIT_BYTES = 9
comptime WORKING_LIMIT = 128*1024*1024
comptime MAX_RECORD = base.MAX_RECORD_BYTES
comptime LAYER_SUFFIX_BYTES = 2


def inside_record(slot: Int) -> List[UInt8]:
    var data = List[UInt8](capacity=5)
    data.append(DRAW_INSIDE)
    _put(data,UInt64(slot),4)
    return data^


def release_record(layer: Int) -> List[UInt8]:
    var data = List[UInt8](capacity=2)
    data.append(RELEASE_CLIP)
    data.append(UInt8(layer))
    return data^


def mark_capacity(layer: Int) -> Int:
    var suffix = LAYER_SUFFIX_BYTES if layer else 0
    # Newly drawn strokes must also fit an editable SVG and a history-free
    # base record. This input guard never shortens an existing journal mark.
    return min(DRAWING_SVG_MAX_MARK_POINTS, base.MAX_COPY_POINTS,
               (MAX_RECORD - MARK_HEADER_BYTES - suffix) // VERTEX_BYTES)


comptime MAX_PAGE = base.MAX_PAGE
# Tiny history commands can exhaust the count before using the frame.
# Check after each large block, which may contain hundreds of objects.
comptime REPLAY_RECORDS = 8192
comptime REPLAY_CHECK_INTERVAL = 8
comptime REPLAY_LARGE_RECORD = 4096
comptime REPLAY_BYTES = 512*1024
comptime REPLAY_NS = 3000000
comptime MAX_MARKS = base.MAX_MARKS


struct Recovery(Movable):
    var library_opened: Bool
    var status: Int
    var admission: Int
    var has_header: Bool
    var prefix: base.PixelPrefix
    var pixel_reader: Optional[OwnedPointer[pixel_wire.LayerReader]]
    var base_remaining: Int
    var page_width: Float32
    var page_height: Float32

    def __init__(out self):
        self.library_opened = False
        self.has_header = False
        self.prefix = base.PixelPrefix()
        self.pixel_reader = None
        self.base_remaining = -1
        self.status = WAITING
        self.admission = ADMITTED
        self.page_width = 0
        self.page_height = 0

    def writable(self) -> Bool:
        return self.status == READY or self.status == SAVING

    def admit(mut self, payload: Int) -> Bool:
        # Commands and append run synchronously on the main thread. Only
        # append reserves bytes. A rejected edit must leave redo intact.
        self.admission = INVALID
        if self.writable() and 0 < payload <= MAX_RECORD:
            self.admission = docs.recovery_admit(payload, 0 if self.has_header else ARCHIVE_HEADER_BYTES)
        return self.admission == ADMITTED

    def admit_curve(mut self, path: BezierPath) raises -> Bool:
        return self.admit(base.pen_payload_bytes(path))

    def admit_mark(mut self, count: Int, layer: Int, grouped: Bool = False) -> Bool:
        # A group carries the layer in its own header and may have one angle byte.
        var extra = symmetry_wire.HEADER+1 if grouped else (LAYER_SUFFIX_BYTES if layer else 0)
        return self.admit(MARK_HEADER_BYTES+count*VERTEX_BYTES+extra)

    def admit_erase(mut self, count: Int) -> Bool:
        return not count or self.admit(1+4*count)

    def admit_move(mut self, count: Int) -> Bool:
        return self.admit(MOVE_HEADER+4*count)

    def remaining(self) -> Int:
        return docs.recovery_remaining()

    def apply(mut self, mut studio: Studio, var data: List[UInt8]) raises:
        self.start_record(studio,data^)
        while self.pixel_reader:
            _ = self.resume_pixels(studio)

    def resume_pixels(mut self, mut studio: Studio) raises -> Bool:
        try:
            if not self.pixel_reader.value()[].advance(studio):
                return False
            self.pixel_reader.value()[].publish(studio)
            self.pixel_reader = None
            return True
        except error:
            self.pixel_reader = None
            raise error^

    def start_record(mut self, mut studio: Studio, var data: List[UInt8]) raises:
        if self.pixel_reader:
            raise Error("Finish the previous pixel record first")
        if not self.has_header:
            var header = decode_archive(data)
            if (len(header.marks) or header.page_width > MAX_PAGE or header.page_height > MAX_PAGE
                    or header.page_width < 1 or header.page_height < 1):
                raise Error("Invalid drawing header")
            self.page_width = Float32(header.page_width)
            self.page_height = Float32(header.page_height)
            self.has_header = True
        elif self.prefix.pending():
            self.prefix.read(studio,data)
        elif self.base_remaining < 0 and len(data) and data[0] == base.MIXED_MANIFEST:
            self.base_remaining = self.prefix.begin(studio,data)
        elif self.base_remaining > 0:
            self.base_remaining = base.read_block(studio, data, self.base_remaining)
        elif (self.base_remaining < 0 and studio.revision == 0 and len(data) >= 9
                and ((len(data) % 2 == 1 and data[0] == base.MANIFEST) or data[0] == base.CLIPPED_MANIFEST
                     or data[0] == base.BLENDED_MANIFEST)):
            self.base_remaining = base.read_manifest(studio, data)
        elif len(data) == 1:
            if data[0] == UNDO_RECORD and studio.cursor:
                studio.undo()
            elif data[0] == REDO_RECORD and studio.can_redo():
                studio.redo()
            else:
                raise Error("Invalid history command")
        elif len(data) >= 2 and data[0] == selection_path_wire.RECORD:
            selection_path_wire.decode(studio,data,self.page_width,self.page_height)
        elif len(data) >= 2 and pixel_wire.staged(data):
            self.pixel_reader = OwnedPointer(pixel_wire.LayerReader(studio,data^))
        elif len(data) >= 2 and (data[0] == pixel_wire.CREATE or data[0] == pixel_wire.PATCH
                                 or data[0] == pixel_wire.EFFECT_CHANGE
                                 or data[0] == pixel_wire.MOVE or data[0] == pixel_wire.DUPLICATE):
            pixel_wire.decode(studio,data^)
        elif len(data) >= 2 and data[0] == ink_wire.RECORD:
            if len(studio.marks) >= MAX_MARKS or not studio.editable(Int(data[1])):
                raise Error("Invalid freehand destination")
            var mark = ink_wire.decode(data)
            studio.current_layer = mark.layer
            studio.append_mark(mark^)
        elif len(data) == 5 and data[0] == DRAW_INSIDE:
            studio.draw_inside(Int(_unsigned(data,1,4)))
        elif len(data) == 2 and data[0] == RELEASE_CLIP:
            studio.release_clip(Int(data[1]))
        elif len(data) == REORDER_BYTES and data[0] == REORDER_LAYER:
            if not studio.move_layer(Int(data[1]),Int(data[2])):
                raise Error("Invalid layer order")
        elif len(data) == 4 and data[0] == LAYER_RECORD:
            var flags = data[3]
            var style = LayerStyle((flags & 1) != 0, (flags & 2) != 0, Int(data[2]),
                BlendMode(Int((flags & ~pixel_wire.LOCK_ALPHA) >> 2)), (flags & pixel_wire.LOCK_ALPHA) != 0)
            if not studio.change_layer(Int(data[1]), style):
                raise Error("Invalid layer change")
        elif len(data) >= 2 and (data[0] == symmetry_wire.RECORD or data[0] == symmetry_wire.BEHIND
                or data[0] == symmetry_wire.RADIAL or data[0] == symmetry_wire.RADIAL_BEHIND):
            symmetry_wire.decode(studio,data)
        elif len(data) >= 2 and (data[0] == replica.BEHIND_RECORD or data[0] == replica.INSERT_RECORD
                or data[0] == replica.BRUSH_RECORD):
            replica.decode(studio, data, behind=True)
        elif len(data) >= 2 and data[0] == replica.FILL_RECORD:
            replica.decode(studio,data,clipped=True)
        elif len(data) >= 2 and data[0] == replica.GROUP_RECORD:
            replica.decode(studio, data)
        elif len(data)%8 == 3 and data[0] == base.PEN:
            base.read_pen(studio, data, True)
        # Tag 80 can also be the low length byte of a legacy mark.
        # Bytes 4–5 hold a nonzero archive version there, but are always
        # zero in a palette's little-endian swatch count (at most 32).
        elif len(data) >= 2 and (data[0] == color_wire.COLOR_SLOTS_RECORD or data[0] == color_wire.COLOR_RANGES_RECORD
                                  or data[0] == color_wire.PALETTE_SLOTS or data[0] == color_wire.PALETTE_RANGES
                                  or data[0] == color_wire.ALL_PAINT_SLOTS
                                  or (data[0] == color_wire.ALL_PAINT_RANGES and len(data) >= color_wire.COLOR_HEADER
                                      and _unsigned(data,4,2) == 0)):
            color_wire.decode_colors(studio, data)
        elif len(data) >= 2 and (data[0] == offset_wire.RECORD or data[0] == offset_wire.CURVES):
            offset_wire.decode(studio,data)
        elif len(data) >= 2 and data[0] == corner_wire.RECORD:
            corner_wire.decode(studio,data)
        elif len(data) >= 2 and (data[0] == anchor_wire.RECORD or data[0] == anchor_wire.HANDLES
                                  or data[0] == anchor_wire.KINDS):
            anchor_wire.decode(studio,data)
        elif len(data) >= 2 and data[0] == knife_wire.RECORD:
            knife_wire.decode(studio,data)
        elif len(data) >= 2 and (data[0] == simplify_wire.RECORD or data[0] == simplify_wire.EXPAND
                                   or data[0] == simplify_wire.PREPEND or data[0] == simplify_wire.APPEND
                                   or data[0] == simplify_wire.REPLACE_FILL
                                   or data[0] == simplify_wire.WARP
                                   or data[0] == simplify_wire.DASHES or data[0] == simplify_wire.REDRAW or data[0] == simplify_wire.TO_PATH):
            simplify_wire.decode(studio,data)
        # Legacy marks start with their byte length, a multiple of eight.
        # Tag 48 needs the exact radial frame size and tag 56 is 9+24*n.
        elif len(data) >= 2 and (data[0] == paint_wire.RECORD or data[0] == paint_wire.BOTH
                                 or data[0] == paint_wire.GRADIENT
                                 or (data[0] == paint_wire.RADIAL and len(data) == paint_wire.SIZE+4+paint_wire.RADIAL_BYTES)
                                 or data[0] == paint_wire.LINEAR_STOPS or data[0] == paint_wire.RADIAL_STOPS):
            paint_wire.decode(studio,data)
        elif len(data) >= 2 and (data[0] == transform_wire.RECORD or data[0] == transform_wire.STRETCH_RECORD):
            transform_wire.decode(studio,data)
        elif len(data) >= 2 and (data[0] == builder_wire.RECORD or data[0] == builder_wire.CURVES):
            builder_wire.decode(studio,data)
        elif len(data) >= 2 and (data[0] == boolean_wire.RECORD or data[0] == boolean_wire.LINEARIZED
                                 or data[0] == boolean_wire.CURVES or data[0] == boolean_wire.DIVISION):
            boolean_wire.decode(studio,data)
        elif len(data) >= 2 and data[0] == contour_wire.RECORD:
            contour_wire.decode(studio,data)
        elif len(data) >= 2 and data[0] == cut_wire.RECORD:
            cut_wire.decode(studio,data)
        elif len(data) >= 2 and data[0] == trim_wire.RECORD:
            trim_wire.decode(studio,data)
        elif (len(data) >= width_wire.HEADER and len(data)%8 == 1
              and (data[0] == width_wire.TO_INK or data[0] == width_wire.WARP_INK)):
            width_wire.read_ink(studio,data)
        elif len(data) >= 2 and data[0] == width_wire.DETAIL:
            width_wire.read_detail(studio,data)
        elif len(data) >= 2 and data[0] == width_wire.REDUCE:
            width_wire.read_reduction(studio,data)
        elif len(data) >= 2 and data[0] == width_wire.RECORD:
            width_wire.decode(studio,data)
        elif len(data) >= 2 and (data[0] == stack_wire.RECORD or data[0] == stack_wire.TRANSFER):
            stack_wire.decode(studio,data)
        elif len(data) >= 2 and data[0] == arrange_wire.RECORD:
            arrange_wire.decode(studio, data)
        elif len(data) >= 2 and data[0] == path_wire.RECORD:
            path_wire.decode(studio, data)
        elif len(data) == PRECISE_BYTES and data[0] == PRECISE_SPLIT:
            if not studio.split_segment(Int(_unsigned(data,1,4)), Int(_unsigned(data,5,4)), _float(data,9)):
                raise Error("Invalid path subdivision parameter")
        elif len(data) == SPLIT_BYTES and data[0] == SPLIT_RECORD:
            if not studio.split_segment(Int(_unsigned(data,1,4)), Int(_unsigned(data,5,4))):
                raise Error("Invalid path subdivision")
        elif len(data) == KNOT_BYTES and data[0] == KNOT_RECORD:
            var knot = BezierKnot(_float(data,10), _float(data,18), _float(data,26),
                                  _float(data,34), _float(data,42), _float(data,50), BezierKind(Int(data[9])))
            if not studio.edit_knot(Int(_unsigned(data,1,4)), Int(_unsigned(data,5,4)), knot):
                raise Error("Invalid curve edit")
        elif len(data) == POINT_BYTES and data[0] == POINT_RECORD:
            var after = InkVertex(_float(data, 9), _float(data, 17), _float(data, 25))
            if not studio.edit_point(Int(_unsigned(data, 1, 4)), Int(_unsigned(data, 5, 4)), after):
                raise Error("Invalid point edit")
        elif len(data) > MOVE_HEADER and len(data) % 4 == 1 and data[0] == MOVE_RECORD:
            var count = (len(data)-MOVE_HEADER)//4
            if count > studio.visible_count():
                raise Error("Invalid selection length")
            var moved = List[Int](capacity=count)
            for start in range(MOVE_HEADER, len(data), 4):
                moved.append(Int(_unsigned(data, start, 4)))
            # Layer selection is transient and need not have been journaled.
            if moved[0] >= len(studio.marks):
                raise Error("Missing moved mark")
            var previous = studio.current_layer
            studio.current_layer = studio.marks[moved[0]].layer
            if not studio.move_marks(moved, _float(data, 1), _float(data, 9)):
                studio.current_layer = previous
                raise Error("Invalid group movement")
        elif len(data) % 4 == 1 and data[0] == ERASE_RECORD:
            # A mark frame always has length divisible by eight. Erase records
            # carry one tag and a sequence of distinct little-endian u32 slots.
            if (len(data)-1)//4 > studio.visible_count():
                raise Error("Invalid erasure length")
            var hits = List[Int]()
            for offset in range(1, len(data), 4):
                var slot = 0
                for b in range(4):
                    slot |= Int(data[offset+b]) << (8*b)
                if (slot >= len(studio.marks) or studio.marks[slot].hidden
                        or not studio.editable(studio.marks[slot].layer)):
                    for prior in hits:
                        studio.marks[prior].hidden = False
                    raise Error("Invalid or duplicate erased slot")
                studio.marks[slot].hidden = True
                hits.append(slot)
            studio.finish_erase(hits)
        else:
            if len(studio.marks) >= MAX_MARKS:
                raise Error("Drawing is too large")
            # Legacy frame sizes are multiples of eight. An optional two-byte
            # trailer keeps the archive payload unmodified and avoids a copy.
            var layer = 0
            if len(data) % 8 == 2:
                layer = Int(data.pop())
                if data.pop() != LAYER_MARK or layer == 0:
                    raise Error("Invalid layer trailer")
            if not studio.editable(layer):
                raise Error("Invalid mark destination")
            var mark = decode_mark(data)
            mark.layer = layer
            for point in mark.points:
                if abs(point.x) > 1e12 or abs(point.y) > 1e12 or point.width > 1e6:
                    raise Error("Mark outside supported drawing range")
            studio.current_layer = layer
            studio.append_mark(mark^)

    def refresh(mut self, mut studio: Studio) -> Bool:
        """Return true only if there's more immediate work to schedule."""
        if self.status != WAITING and self.status != SAVING:
            return False
        if not self.library_opened:
            docs.open_library(WORKING_LIMIT, restore_selected=True, create_if_empty=True)
            self.library_opened = True
        var consumed = 0
        var previous = 0
        var start = perf_counter_ns()
        for ordinal in range(REPLAY_RECORDS):
            if (ordinal and (ordinal % REPLAY_CHECK_INTERVAL == 0 or previous >= REPLAY_LARGE_RECORD)
                    and perf_counter_ns()-start >= REPLAY_NS):
                return True
            # Even a four-byte record can turn millions of pixels. Yield
            # between tile batches and consume no later history until done.
            if self.pixel_reader:
                try:
                    while not self.resume_pixels(studio):
                        if perf_counter_ns()-start >= REPLAY_NS:
                            return True
                except:
                    self.status = READ_ONLY
                    return False
                if perf_counter_ns()-start >= REPLAY_NS:
                    return True
            var size = docs.recovery_next()
            if size <= 0:
                self.status = READ_ONLY if size == READY and (self.base_remaining > 0 or self.prefix.pending()) else size
                return False
            if size > MAX_RECORD:
                self.status = READ_ONLY
                return False
            if consumed and size > REPLAY_BYTES-consumed:
                return True
            var data = List[UInt8](length=size, fill=0)
            if not docs.recovery_read(data):
                self.status = READ_ONLY
                return False
            try:
                self.start_record(studio, data^)
            except:
                self.status = READ_ONLY
                return False
            previous = size
            consumed += size
            if consumed >= REPLAY_BYTES:
                return True
        return True

    def write(mut self, var data: List[UInt8]):
        if not self.writable():
            return
        if len(data) > MAX_RECORD or not docs.recovery_write(data):
            self.status = FAILED
        else:
            self.status = SAVING

    def header(mut self, width: Float32, height: Float32) raises:
        if not self.has_header:
            self.write(encode_archive(Studio(), Float64(width), Float64(height)))
            self.has_header = True

    def reorder(mut self, mut studio: Studio, index: Int, target: Int) -> Bool:
        if not self.has_header or not self.admit(REORDER_BYTES) or not studio.move_layer(index,target):
            return False
        var data = List[UInt8](capacity=REORDER_BYTES)
        data.append(REORDER_LAYER)
        data.append(UInt8(index))
        data.append(UInt8(target))
        self.write(data^)
        return True

    def layer(mut self, index: Int, style: LayerStyle, width: Float32, height: Float32):
        if not self.writable():
            return
        try:
            self.header(width, height)
            var command = List[UInt8]()
            command.append(LAYER_RECORD)
            command.append(UInt8(index))
            command.append(UInt8(style.opacity))
            var flags = UInt8(style.visible) | (UInt8(style.locked) << 1) | (UInt8(style.mode.value) << 2)
            command.append(flags | (pixel_wire.LOCK_ALPHA if style.alpha_locked else UInt8(0)))
            self.write(command^)
        except:
            self.status = FAILED

    def prepare_ink(mut self, studio: Studio, filled: Bool) -> List[UInt8]:
        # Measure only actual vertices. LiveInk.finish clears predictions
        # without changing them. Reserve no record buffer on refusal.
        self.admission = INVALID
        if studio.active and studio.editable(studio.current_layer) and len(studio.marks) < MAX_MARKS:
            try:
                ref points = studio.live.points
                var flags = ink_wire.measure(points,filled)
                var size = ink_wire.size(len(points),flags)
                if self.admit(size):
                    var data = List[UInt8](capacity=size)
                    ink_wire._append(data,points,studio.current_layer,studio.color,flags)
                    return data^
            except:
                self.admission = INVALID
        return List[UInt8]()

    def publish_ink(mut self, var data: List[UInt8], width: Float32, height: Float32):
        try:
            self.header(width,height)
            self.write(data^)
        except:
            self.status = FAILED

    def curve(mut self, studio: Studio, width: Float32, height: Float32):
        if not self.writable():
            return
        try:
            self.header(width, height)
            self.write(base.pen_record(studio, len(studio.marks)-1))
        except:
            self.status = FAILED

    def history(mut self, op: UInt8):
        var command = List[UInt8]()
        command.append(op)
        self.write(command^)

    def recolor(mut self, mut studio: Studio, slots: List[Int], paint: UInt32) -> Bool:
        if self.writable():
            try:
                var command = color_wire.encode_colors(slots, paint, studio.current_layer)
                if self.admit(len(command)) and studio.recolor(slots, paint):
                    self.write(command^)
                    return True
            except:
                return False
        return False

    def erase(mut self, hits: List[Int]):
        if not self.writable() or not len(hits):
            return
        var command = List[UInt8](capacity=1+4*len(hits))
        command.append(ERASE_RECORD)
        for slot in hits:
            for b in range(4):
                command.append(UInt8((slot >> (b*8)) & 255))
        self.write(command^)

    @staticmethod
    def split_command(slot: Int, segment: Int, t: Float64) -> List[UInt8]:
        var command = List[UInt8](capacity=SPLIT_BYTES if t == 0.5 else PRECISE_BYTES)
        command.append(SPLIT_RECORD if t == 0.5 else PRECISE_SPLIT)
        _put(command, UInt64(slot), 4)
        _put(command, UInt64(segment), 4)
        if t != 0.5:
            _put_float(command,t)
        return command^

    def knot(mut self, edit: KnotEdit):
        var command = List[UInt8](capacity=KNOT_BYTES)
        command.append(KNOT_RECORD)
        _put(command, UInt64(edit.slot), 4)
        _put(command, UInt64(edit.index), 4)
        command.append(UInt8(edit.after.outgoing.value))
        _put_float(command, edit.after.x)
        _put_float(command, edit.after.y)
        _put_float(command, edit.after.in_x)
        _put_float(command, edit.after.in_y)
        _put_float(command, edit.after.out_x)
        _put_float(command, edit.after.out_y)
        self.write(command^)

    def point(mut self, edit: PointEdit):
        var command = List[UInt8](capacity=POINT_BYTES)
        command.append(POINT_RECORD)
        _put(command, UInt64(edit.slot), 4)
        _put(command, UInt64(edit.index), 4)
        _put_float(command, edit.after.x)
        _put_float(command, edit.after.y)
        _put_float(command, edit.after.width)
        self.write(command^)

    def move(mut self, slots: List[Int], dx: Float64, dy: Float64):
        if not self.writable() or not len(slots):
            return
        var command = List[UInt8](capacity=MOVE_HEADER+4*len(slots))
        command.append(MOVE_RECORD)
        _put_float(command, dx)
        _put_float(command, dy)
        for slot in slots:
            _put(command, UInt64(slot), 4)
        self.write(command^)
