"""One component instance for the lifetime of the page's Wasm module."""
from std.memory import Pointer
from std.memory.alloc import alloc, Layout
from moxi import ACTION_KIND, ACTION_PRESS, ColumnView, Event, Rect
from moxi.event import TEXT_INPUT_KIND, KEY_DOWN_KIND, KEY_ENTER
from moxi.view_node import BUTTON_KIND, CHECKBOX_KIND, TEXT_INPUT_VIEW_KIND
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
def widget_event(
    address: Int64, id: Int32, kind: Int32, text_address: Int64, byte_count: Int32
) abi("C") -> Int32:
    var ptr = PagePtr(unsafe_from_address=Int(address))
    var event = Event()
    event.set_target(Int(id))
    event.kind = Int(kind)
    for node in ptr[].view.children:
        if node.id != event.target or not node.enabled:
            continue
        if event.kind == ACTION_KIND and (node.kind == BUTTON_KIND or node.kind == CHECKBOX_KIND):
            event.action_id = ACTION_PRESS
        elif event.kind == KEY_DOWN_KIND and node.kind == TEXT_INPUT_VIEW_KIND:
            event.key = KEY_ENTER
        elif event.kind == TEXT_INPUT_KIND and node.kind == TEXT_INPUT_VIEW_KIND:
            var bytes = Pointer[UInt8, MutUntrackedOrigin](unsafe_from_address=Int(text_address))
            try:
                event.text = String(from_utf8=Span(unsafe_ptr=bytes, length=Int(byte_count)))
            except:
                return 0
            event.replacement_start = 0
            event.replacement_end = node.text.count_codepoints()
        else:
            return 0
        return Int32(ptr[].model.update(event, ptr[].view))
    return 0
