"""Shared ownership and wire constants for the two experimental adapters."""
from std.ffi import external_call
from moxi import App, Component

comptime OK = 0
comptime INVALID_HANDLE = -1
comptime INVALID_INPUT = -2
comptime EXPORT_UNSUPPORTED = -3
comptime MAX_TEXT_BYTES = 512
comptime MAX_DIMENSION = 4096

comptime CAP_TEXT = 1
comptime CAP_WHEEL = 2
comptime CAP_ANIMATION = 4
comptime CAP_GRAPH = 8

struct BrowserState[C: Component & Deinitable]:
    var app: App[Self.C]
    var handled: Bool

    def __init__(out self, var app: App[Self.C]):
        self.app = app^
        self.handled = False

def resolve(handle: Int64) -> Int64:
    return external_call["moxi_resolve", Int64](handle)
