"""C entry points shared by all Mojo apps implementing the portable host contract."""
from std.ffi import external_call
from std.builtin.rebind import downcast
from std.memory.alloc import alloc, dealloc, Layout, Allocation
from std.memory import Pointer
from std.time import perf_counter_ns
from std.sys import align_of, size_of
from application import App
from moxi import app_host
from moxi.host_documents import (
    COPY_FAILED, IMPORT_REJECT, DocumentTransfer, HostedDocuments, PreparedImage, continue_copy,
)

comptime _STATE_HEADER_BYTES = app_host.STATE_ALIGNMENT
comptime _STATE_EMPTY = UInt8(0)
comptime _STATE_LIVE = UInt8(1)


def _storage() -> Pointer[UInt8, MutUntrackedOrigin]:
    return external_call["moxi_host_app_state", Pointer[UInt8, MutUntrackedOrigin]]()


def _initialized() -> Bool:
    return _storage()[] == _STATE_LIVE


def _state[T: app_host.HostedApp]() -> Pointer[T, MutUntrackedOrigin]:
    """Borrow live app state after its lifetime header, aligning SIMD fields."""
    comptime extra = max(align_of[T]() - app_host.STATE_ALIGNMENT, 0)
    comptime assert _STATE_HEADER_BYTES + size_of[T]() + extra <= app_host.STATE_BYTES, "App exceeds host state storage"
    var base = _storage().unsafe_offset(_STATE_HEADER_BYTES)
    var padding = (-Int(base)) & (align_of[T]() - 1)
    return base.unsafe_offset(padding).unsafe_bitcast[T]()


comptime _Image = Optional[PreparedImage]


struct _Documents[T: app_host.HostedApp]:
    """Keep the C ABI available even when an app omits document services."""

    @staticmethod
    def import_kind(data: Pointer[UInt8, MutUntrackedOrigin],
                             length: Int, size: Int) -> Int32:
        comptime if conforms_to(Self.T, HostedDocuments):
            if not 0 < length <= 256 or length > size:
                return 0
            return Int32(downcast[Self.T, HostedDocuments].import_kind(Span(unsafe_ptr=data, length=length), size))
        else:
            return IMPORT_REJECT

    @staticmethod
    def import_drawing(context: Int) -> Int32:
        comptime if conforms_to(Self.T, HostedDocuments):
            return downcast[Self.T, HostedDocuments].import_drawing(DocumentTransfer(context))
        else:
            return 0

    @staticmethod
    def import_image(context: Int) -> Int32:
        comptime if conforms_to(Self.T, HostedDocuments):
            return downcast[Self.T, HostedDocuments].import_image(DocumentTransfer(context))
        else:
            return 0

    @staticmethod
    def image_budget() -> Int:
        comptime if conforms_to(Self.T, HostedDocuments):
            return rebind[downcast[Self.T, HostedDocuments]](_state[Self.T]()[]).image_budget() if _initialized() else 0
        else:
            return 0

    @staticmethod
    def prepare_image(context: Int, budget: Int) -> Int:
        comptime if conforms_to(Self.T, HostedDocuments):
            if budget <= 0:
                return 0
            try:
                var image = downcast[Self.T, HostedDocuments].prepare_image(DocumentTransfer(context),budget)
                var slot = alloc(Layout[_Image].single())
                slot.unsafe_ptr().unsafe_write(_Image(image^))
                return Int(slot^.unsafe_leak())
            except:
                return 0
        else:
            return 0

    @staticmethod
    def finish_image(handle: Int, apply: Int32) -> Int32:
        """Consume exactly once, even if the source window has closed."""
        comptime if conforms_to(Self.T, HostedDocuments):
            if not handle:
                return 0
            var slot = Pointer[_Image, MutUntrackedOrigin](unsafe_from_address=handle)
            var image = slot[].take()
            slot.unsafe_deinit_pointee()
            dealloc(Allocation(unsafe_owned_ptr=slot,layout=Layout[_Image].single()))
            if apply and _initialized():
                return rebind[downcast[Self.T, HostedDocuments]](_state[Self.T]()[]).place_image(image^)
            return 0
        else:
            return 0

    @staticmethod
    def import_paths(context: Int) -> Int32:
        comptime if conforms_to(Self.T, HostedDocuments):
            return downcast[Self.T, HostedDocuments].import_paths(DocumentTransfer(context))
        else:
            return 0

    @staticmethod
    def drawing_copy(context: Int, first: Int32) -> Int32:
        comptime if conforms_to(Self.T, HostedDocuments):
            if _initialized():
                return rebind[downcast[Self.T, HostedDocuments]](_state[Self.T]()[]).drawing_copy(DocumentTransfer(context), first != 0)
            return 0
        else:
            return COPY_FAILED

    @staticmethod
    def drawing_copy_slice(context: Int, first: Int32) -> Int32:
        """Advance on the window thread until a terminal result or a frame budget."""
        comptime if conforms_to(Self.T, HostedDocuments):
            if not _initialized():
                return COPY_FAILED
            var start = perf_counter_ns()
            var app = _state[Self.T]()
            var steps = 0
            while True:
                var result = rebind[downcast[Self.T, HostedDocuments]](app[]).drawing_copy(DocumentTransfer(context), first != 0 and steps == 0)
                steps += 1
                if not continue_copy(result, steps, perf_counter_ns()-start):
                    return result
        else:
            return COPY_FAILED


@export
def moxi_app_import_kind(data: Pointer[UInt8, MutUntrackedOrigin],
                         length: Int, size: Int) abi("C") -> Int32:
    return _Documents[App].import_kind(data, length, size)


@export
def moxi_app_import_drawing(context: Int) abi("C") -> Int32:
    return _Documents[App].import_drawing(context)


@export
def moxi_app_import_image(context: Int) abi("C") -> Int32:
    return _Documents[App].import_image(context)


@export
def moxi_app_image_budget() abi("C") -> Int:
    return _Documents[App].image_budget()


@export
def moxi_app_prepare_image(context: Int, budget: Int) abi("C") -> Int:
    return _Documents[App].prepare_image(context, budget)


@export
def moxi_app_finish_image(handle: Int, apply: Int32) abi("C") -> Int32:
    return _Documents[App].finish_image(handle, apply)


@export
def moxi_app_import_paths(context: Int) abi("C") -> Int32:
    return _Documents[App].import_paths(context)


@export
def moxi_app_drawing_copy(context: Int, first: Int32) abi("C") -> Int32:
    return _Documents[App].drawing_copy(context, first)


@export
def moxi_app_drawing_copy_slice(context: Int, first: Int32) abi("C") -> Int32:
    return _Documents[App].drawing_copy_slice(context, first)


@export
def moxi_app_reset() abi("C"):
    moxi_app_destroy()
    # Assignment would first destroy uninitialized bytes. Initialize the value
    # in place, then publish its lifetime to subsequent host calls.
    try:
        _state[App]().unsafe_write(App())
        _storage()[] = _STATE_LIVE
    except e:
        _ = e


@export
def moxi_app_destroy() abi("C"):
    if _initialized():
        _storage()[] = _STATE_EMPTY
        _state[App]().unsafe_deinit_pointee()


@export
def moxi_app_frame(width: Float32, height: Float32, top_inset: Float32,
                   bottom_inset: Float32, dt: Float32) abi("C") -> Int32:
    if not _initialized():
        return 0
    return Int32(_state[App]()[].frame(width, height, top_inset, bottom_inset, dt))


@export
def moxi_app_input(kind: Int32, id: Int32, x: Float32, y: Float32) abi("C"):
    if not _initialized():
        return
    _state[App]()[].input(kind, id, x, y)


@export
def moxi_app_text_input(id: Int32, value: Pointer[UInt8, MutUntrackedOrigin]) abi("C"):
    if not _initialized():
        return
    # The host owns the bytes only for this call. String copies them into
    # managed app memory, preserving non-ASCII text without a fixed byte cap.
    _state[App]()[].text_input(id, String(unsafe_from_utf8_ptr=value))


@export
def moxi_app_ink_input(sample: Pointer[app_host.InkInput, MutUntrackedOrigin]) abi("C"):
    comptime assert size_of[app_host.InkInput]() == 48
    if _initialized():
        _state[App]()[].ink_input(sample[])
