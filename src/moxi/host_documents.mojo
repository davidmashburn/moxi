"""Portable, window-scoped document services.

Only the host adapter interprets transfer handles. A transfer is borrowed for
one import or copy call. Read/write and SVG delivery are synchronous. The
host publishes a staging area only after the producer reports success.
"""
from .pixel_tiles import PixelPlane
from std.ffi import external_call

comptime IMPORT_REJECT = 0
comptime IMPORT_EDITABLE = 1
comptime IMPORT_PATHS = 2
comptime IMPORT_TOO_LARGE = 3
comptime IMPORT_IMAGE = 4
comptime COPY_FAILED = 0
comptime COPY_MORE = 1
comptime COPY_DONE = 2


# Multi-record sinks may ask for one bounded turn instead of a single step.
# A step can validate input without writing a record. Count those steps too.
comptime COPY_SLICE_STEPS = 32
comptime COPY_SLICE_NS = 2_000_000


def continue_copy(status: Int32, steps: Int, elapsed_ns: Int) -> Bool:
    return status == COPY_MORE and steps < COPY_SLICE_STEPS and 0 <= elapsed_ns < COPY_SLICE_NS


comptime _LIST = 0
comptime _IMPORT = 1
comptime _PLACE = 3
comptime _COPY = 2


def open_library(file_limit: Int, restore_selected: Bool, create_if_empty: Bool):
    """Open once per window. The backend owns physical locations and migration."""
    external_call["moxi_host_open_library", NoneType](
        Int64(file_limit), Int32(restore_selected), Int32(create_if_empty))


def show_library():
    external_call["moxi_host_drawings", NoneType](Int32(_LIST))


def choose_import():
    external_call["moxi_host_drawings", NoneType](Int32(_IMPORT))


def choose_image_layer():
    """Pick an image for insertion into this window's current document."""
    external_call["moxi_host_drawings", NoneType](Int32(_PLACE))


@fieldwise_init
struct PreparedImage(Movable):
    """Owned pixels and application payload prepared without borrowing a window."""
    var plane: PixelPlane
    var record: List[UInt8]


def save_copy():
    external_call["moxi_host_drawings", NoneType](Int32(_COPY))


@fieldwise_init
struct DocumentTransfer(ImplicitlyCopyable):
    var _handle: Int

    def read[origin: MutOrigin](self, data: Span[UInt8, origin]) raises -> Int:
        var n = external_call["moxi_host_drawing_read", Int](self._handle, data.unsafe_ptr(), len(data))
        if n < 0 or n > len(data):
            raise Error("Cannot read document")
        return n

    def write(self, data: List[UInt8]) raises:
        if not 0 < len(data) <= 0x7fffffff or not external_call["moxi_host_drawing_write", Int32](
                self._handle, data.unsafe_ptr(), Int32(len(data))):
            raise Error("Cannot stage document record")


# Admission is advisory. Only append reserves space. Positive next sizes
# remain pending until consumed, so replay may yield between records.
comptime ADMITTED = 1
comptime INVALID = -1
comptime FILE_LIMIT = -2
comptime QUEUE_LIMIT = -3
comptime READY = 0
comptime WAITING = -1
comptime READ_ONLY = -2
comptime FAILED = -3
comptime NO_SPACE = -4
comptime SAVING = -5


def recovery_admit(size: Int, header_bytes: Int) -> Int:
    if not 0 < size <= 0x7fffffff or not 0 <= header_bytes <= 0x7fffffff:
        return INVALID
    return Int(external_call["moxi_host_recovery_admit", Int32](Int32(size), Int32(header_bytes)))


def recovery_remaining() -> Int:
    return Int(external_call["moxi_host_recovery_remaining", Int64]())


def recovery_next() -> Int:
    return Int(external_call["moxi_host_recovery_next", Int32]())


def recovery_read(mut data: List[UInt8]) -> Bool:
    return 0 < len(data) <= 0x7fffffff and external_call["moxi_host_recovery_read", Int32](
        data.unsafe_ptr(), Int32(len(data))) != 0


def recovery_write(data: List[UInt8]) -> Bool:
    return 0 < len(data) <= 0x7fffffff and external_call["moxi_host_recovery_write", Int32](
        data.unsafe_ptr(), Int32(len(data))) != 0


# One export at a time per window. Producers yield on backpressure and
# resume on a host refresh. Finish queues publication, never implies a save.
def begin_svg(editable: Bool) -> Bool:
    return external_call["moxi_host_svg_begin", Int32](Int32(editable)) != 0


comptime DOCUMENT_OPENRASTER = 2


def begin_openraster() -> Bool:
    return external_call["moxi_host_document_begin", Int32](Int32(DOCUMENT_OPENRASTER)) != 0


# The original stream callbacks carry opaque bytes, including embedded NUL.
def document_ready() -> Bool:
    return external_call["moxi_host_svg_ready", Int32]() != 0


def write_document(data: Span[UInt8, _]) -> Int:
    return external_call["moxi_svg_sink_write", Int](Int(0), data.unsafe_ptr(), len(data))


def finish_document(result: Int32):
    external_call["moxi_host_svg_finish", NoneType](result)


def svg_ready() -> Bool:
    return document_ready()


def write_svg(data: Span[UInt8, _]) -> Int:
    return write_document(data)


def finish_svg(result: Int32):
    finish_document(result)


def begin_png(width: Int, height: Int) -> Bool:
    return (0 < width <= 0x7fffffff and 0 < height <= 0x7fffffff and
            external_call["moxi_host_png_begin", Int32](Int32(width), Int32(height)) != 0)


def acquire_png(row: Int) -> Int:
    """Positive rows require exactly one submit. Zero waits. Negative ends."""
    return Int(external_call["moxi_host_png_acquire", Int32](Int32(row)))


def png_margin() -> Int:
    """Include this many additional source rows above and below the strip."""
    return Int(external_call["moxi_host_png_margin", Int32]())


def submit_png() -> Bool:
    return external_call["moxi_host_png_submit", Int32]() != 0


def cancel_png():
    external_call["moxi_host_png_cancel", NoneType]()


trait HostedDocuments:
    """Opt in alongside HostedApp. Unsupported operations fail without changing state."""

    @staticmethod
    def import_kind(prefix: Span[UInt8, _], size: Int) -> Int:
        """Classify a bounded prefix without consuming the document stream."""
        return IMPORT_REJECT

    @staticmethod
    def import_drawing(context: DocumentTransfer) -> Int32:
        """Optional background read, with no access to window or presenter state."""
        return 0

    @staticmethod
    def import_image(context: DocumentTransfer) -> Int32:
        """Read an image into a staged drawing without touching live state."""
        return 0

    def image_budget(self) -> Int:
        """Remaining decoded bytes for image placement, zero if unavailable."""
        return 0

    @staticmethod
    def prepare_image(context: DocumentTransfer, budget: Int) raises -> PreparedImage:
        """Decode on a worker without touching window state."""
        raise Error("Image placement unavailable")

    def place_image(mut self, var image: PreparedImage) -> Int32:
        """Finish a pending image placement on the originating UI thread."""
        return 0

    @staticmethod
    def import_paths(context: DocumentTransfer) -> Int32:
        """Optional ordinary SVG import on the library worker."""
        return 0

    def drawing_copy(mut self, context: DocumentTransfer, first: Bool) -> Int32:
        """Emit one history-free record on the window thread, returning failure, more or done."""
        return 0
