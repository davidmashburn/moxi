"""Write an editable OpenRaster file to a private forward-only staging sink.

Advance at most one PNG block or one bounded text fragment. Measure, then
replay each member so even non-seekable hosts can write final ZIP headers.
Only publish on success. Discard the writer and staging data after any error.
"""
from moxi.pixel_thumbnail import ThumbnailRows
from moxi.pixel_tiles import TileBounds
from moxi.png_writer import PngWriter, EditableRows
from moxi.zip_writer import ZipWriter, ZIP_CHUNK
from .openraster import _MIME, _STACK, _PREVIEW, _THUMBNAIL
from .ora_manifest import layer_path, stack_xml
from .ora_preview import MergedRows
from .studio import Studio

# Positive members are stable pixel layer IDs.
comptime _TYPE = -3
comptime _XML = -2
comptime _MERGED = -1
comptime _MINI = 0


struct OpenRasterWriter(Movable):
    var output: List[UInt8]
    var _zip: ZipWriter
    var _png: PngWriter
    var _rows: MergedRows
    var _page: TileBounds
    var _xml: String
    var _member: Int
    var _offset: Int
    var _replay: Bool
    var _finished: Bool
    var _revision: UInt64
    var _selected: Int
    var _count: Int

    def __init__(out self, book: Studio, width: Float64, height: Float64) raises:
        self._xml = stack_xml(book,width,height)
        self._page = TileBounds(0,0,Int(width),Int(height))
        self._rows = MergedRows(book,Int(width),Int(height))
        self._png = PngWriter(self._page)
        self._zip = ZipWriter()
        self.output = List[UInt8]()
        self._member = _TYPE
        self._offset = 0
        self._replay = False
        self._finished = False
        self._revision = book.revision
        self._selected = book.current_layer
        self._count = book.pixel_count

    def progress(self) -> String:
        if self._member < _MERGED:
            return "Preparing ORA layers"
        if self._member <= _MINI:
            return "Rendering ORA preview"
        return String("Saving ORA layer ",min(self._member,self._count)," of ",self._count)

    def _name(self) -> String:
        if self._member == _TYPE:
            return "mimetype"
        if self._member == _XML:
            return _STACK
        if self._member == _MERGED:
            return _PREVIEW
        if self._member == _MINI:
            return _THUMBNAIL
        return layer_path(self._member)

    def _reset_png(mut self, book: Studio) raises:
        if self._member == _MERGED:
            self._png = PngWriter(self._page)
        elif self._member == _MINI:
            ref thumb = self._rows.thumbnail
            self._png = PngWriter(TileBounds(0,0,thumb.width,thumb.height))
        elif 1 <= self._member <= self._count:
            ref plane = book.planes[self._member-1]
            self._png = PngWriter(TileBounds(0,0,plane.width,plane.height))

    @staticmethod
    def _text(mut archive: ZipWriter, mut offset: Int, replay: Bool, data: String) raises -> Bool:
        var end = min(data.byte_length(),offset+ZIP_CHUNK)
        var block = data.as_bytes()[offset:end]
        if replay:
            archive.write(block)
        else:
            archive.measure(block)
        offset = end
        return end == data.byte_length()

    def _step(mut self, book: Studio) raises -> Bool:
        if self._member == _TYPE:
            return Self._text(self._zip,self._offset,self._replay,_MIME)
        if self._member == _XML:
            return Self._text(self._zip,self._offset,self._replay,self._xml)
        var done: Bool
        if self._member == _MERGED:
            done = self._png.advance_rows(self._rows,book)
        elif self._member == _MINI:
            var reader = ThumbnailRows()
            done = self._png.advance_rows(reader,self._rows.thumbnail)
        else:
            var rows = EditableRows()
            done = self._png.advance_rows(rows,book.planes[self._member-1])
        if self._replay:
            self._zip.write(self._png.output[:])
        else:
            self._zip.measure(self._png.output[:])
        return done

    def advance(mut self, book: Studio) raises -> Bool:
        """Drain output even on the final call. Measuring steps may emit nothing."""
        self.output.clear()
        if self._finished:
            return True
        if (self._revision != book.revision or self._selected != book.current_layer
                or self._count != book.pixel_count or book.active or book.pixel_target >= 0):
            raise Error("Drawing changed during ORA export")
        if self._member > self._count:
            self._zip.finish()
            swap(self.output,self._zip.output)
            self._finished = True
            return True
        var last = self._step(book)
        if self._replay:
            swap(self.output,self._zip.output)
            if last:
                self._zip.end()
                self._member += 1
                self._offset = 0
                self._replay = False
                self._reset_png(book)
        elif last:
            self._zip.begin(self._name())
            swap(self.output,self._zip.output)
            self._offset = 0
            self._replay = True
            if self._member == _MERGED:
                self._rows.capture = False
            self._reset_png(book)
        return False
