"""C entry points shared by all Mojo apps implementing the portable host contract."""
from std.ffi import external_call
from std.memory import Pointer
from std.sys import align_of, size_of
from application import App
from moxi import app_host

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
