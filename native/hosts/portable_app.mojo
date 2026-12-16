"""C entry points shared by all Mojo apps implementing the portable host contract."""
from std.ffi import external_call
from std.memory import Pointer
from std.sys import align_of, size_of
from application import App
from moxi import app_host


def _state[T: app_host.HostedApp]() -> Pointer[T, MutUntrackedOrigin]:
    """Borrow this window's app storage, aligning SIMD state within the block."""
    comptime extra = max(align_of[T]() - app_host.STATE_ALIGNMENT, 0)
    comptime assert size_of[T]() + extra <= app_host.STATE_BYTES, "App exceeds host state storage"
    var base = external_call["moxi_host_app_state", Pointer[UInt8, MutUntrackedOrigin]]()
    var padding = (-Int(base)) & (align_of[T]() - 1)
    return base.unsafe_offset(padding).unsafe_bitcast[T]()


@export
def moxi_app_reset() abi("C"):
    _state[App]()[] = App()


@export
def moxi_app_frame(width: Float32, height: Float32, top_inset: Float32,
                   bottom_inset: Float32, dt: Float32) abi("C") -> Int32:
    return Int32(_state[App]()[].frame(width, height, top_inset, bottom_inset, dt))


@export
def moxi_app_input(kind: Int32, id: Int32, x: Float32, y: Float32) abi("C"):
    _state[App]()[].input(kind, id, x, y)
