"""One component instance for the lifetime of the page's Wasm module."""
from std.memory import Pointer
from std.memory.alloc import alloc, Layout
from moxi import ACTION_PRESS, ActionEvent, ColumnView, Event, Rect
from app import Page
from web_view import publish_widgets


struct MountedPage:
    var model: Page
    var view: ColumnView

    def __init__(out self):
        self.model = Page()
        self.view = self.model.build(Rect(0, 0, 1, 1))


comptime PagePtr = Pointer[MountedPage, MutUntrackedOrigin]


@export
def mount() abi("C") -> Int64:
    var allocation = alloc(Layout[MountedPage].single())
    var ptr = allocation^.unsafe_leak()
    ptr.unsafe_write(MountedPage())
    return Int64(Int(ptr))


@export
def render(address: Int64, width: Float32, height: Float32) abi("C"):
    var ptr = PagePtr(unsafe_from_address=Int(address))
    ptr[].view = ptr[].model.build(Rect(0, 0, width, height))
    publish_widgets(ptr[].view)


@export
def activate(address: Int64, id: Int32) abi("C") -> Int32:
    var ptr = PagePtr(unsafe_from_address=Int(address))
    var event = Event(ActionEvent(ACTION_PRESS))
    event.set_target(Int(id))
    return Int32(ptr[].model.update(event, ptr[].view))
