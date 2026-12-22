"""Bounded experimental browser ABI. Addresses never cross the exported API.

The per-instance host registry resolves opaque, never-reused handles. Imports
are synchronous and trusted; input validation precedes application mutation.
"""
from std.ffi import external_call
from std.memory import Pointer
from std.memory.alloc import alloc, dealloc, Allocation, Layout as MemoryLayout
from std.math import isfinite
from moxi import Rect, Point, Event, SvgSceneRenderer
from moxi.event import (
    POINTER_DOWN_KIND, POINTER_UP_KIND, POINTER_MOVE_KIND, POINTER_CANCEL_KIND,
    SCROLL_KIND, KEY_DOWN_KIND, TEXT_INPUT_KIND, FRAME_TICK_KIND, ACTION_KIND,
)
from support import (
    BrowserState, resolve, OK, INVALID_HANDLE, INVALID_INPUT, MAX_TEXT_BYTES,
    MAX_DIMENSION, CAP_TEXT, CAP_WHEEL, CAP_ANIMATION,
)
from adapter import Model, CAPABILITIES, accepts_input, create_app, dispatch, project, wants_animation

comptime State = BrowserState[Model]
comptime StatePointer = Pointer[State, MutUntrackedOrigin]
comptime DIRTY = 1
comptime ANIMATING = 2
comptime HANDLED = 4

@export
def moxi_abi_version() abi("C") -> Int32:
    return 1

@export
def moxi_capabilities() abi("C") -> Int32:
    return CAPABILITIES

@export
def moxi_status(handle: Int64) abi("C") -> Int32:
    var address = resolve(handle)
    if address == 0:
        return INVALID_HANDLE
    var ptr = StatePointer(unsafe_from_address=Int(address))
    var flags: Int32 = 0
    if ptr[].app.needs_frame():
        flags |= DIRTY
    if wants_animation(ptr[].app):
        flags |= ANIMATING
    if ptr[].handled:
        flags |= HANDLED
    return flags

def valid_size(width: Float32, height: Float32) -> Bool:
    return isfinite(width) and isfinite(height) and width >= 320 and height >= 320 and width <= MAX_DIMENSION and height <= MAX_DIMENSION

def input_text() raises -> String:
    var count = Int(external_call["moxi_text_size", Int32]())
    var data = List[UInt8]()
    for i in range(count):
        data.append(UInt8(external_call["moxi_text_byte", Int32](Int32(i))))
    return String(from_utf8=data)

@export
def moxi_create(width: Float32, height: Float32, sample: Int32) abi("C") -> Int64:
    if not valid_size(width, height) or (sample != 0 and sample != 1):
        return 0
    if external_call["moxi_can_create", Int32]() == 0 or not accepts_input(sample):
        return 0
    try:
        var state = State(create_app(Rect(0, 0, width, height), sample))
        var allocation = alloc(MemoryLayout[State].single())
        var ptr = allocation^.unsafe_leak()
        ptr.unsafe_write(state^)
        return external_call["moxi_register", Int64](Int64(Int(ptr)))
    except:
        return 0

@export
def moxi_destroy(handle: Int64) abi("C") -> Int32:
    var address = resolve(handle)
    if address == 0:
        return INVALID_HANDLE
    var ptr = StatePointer(unsafe_from_address=Int(address))
    external_call["moxi_forget", NoneType](handle)
    ptr.unsafe_deinit_pointee()
    dealloc(Allocation(unsafe_owned_ptr=ptr, layout=MemoryLayout[State].single()))
    return OK

@export
def moxi_resize(handle: Int64, width: Float32, height: Float32) abi("C") -> Int32:
    var address = resolve(handle)
    if address == 0:
        return INVALID_HANDLE
    var ptr = StatePointer(unsafe_from_address=Int(address))
    if not valid_size(width, height):
        return INVALID_INPUT
    _ = ptr[].app.resize(Rect(0, 0, width, height))
    return OK

@export
def moxi_event(handle: Int64, kind: Int32, x: Float32, y: Float32, value: Float32, key: Int32, modifiers: Int32) abi("C") -> Int32:
    var address = resolve(handle)
    if address == 0:
        return INVALID_HANDLE
    var ptr = StatePointer(unsafe_from_address=Int(address))
    if not isfinite(x) or not isfinite(y) or not isfinite(value) or abs(x) > 1000000 or abs(y) > 1000000 or abs(value) > 1000 or modifiers < 0 or modifiers > 15:
        return INVALID_INPUT
    var event = Event()
    event.kind = Int(kind)
    event.position = Point(x, y)
    event.modifiers = Int(modifiers)
    if kind == POINTER_DOWN_KIND or kind == POINTER_UP_KIND or kind == POINTER_MOVE_KIND or kind == POINTER_CANCEL_KIND:
        pass
    elif kind == SCROLL_KIND:
        comptime if (CAPABILITIES & CAP_WHEEL) == 0:
            return INVALID_INPUT
        event.scroll_delta = Point(0, value)
    elif kind == KEY_DOWN_KIND:
        event.key = Int(key)
    elif kind == FRAME_TICK_KIND:
        comptime if (CAPABILITIES & CAP_ANIMATION) == 0:
            return INVALID_INPUT
        event.delta_seconds = 1.0 / 60.0
    elif kind == ACTION_KIND:
        event.target = Int(key)
        event.action_id = Int(value)
    elif kind == TEXT_INPUT_KIND:
        comptime if (CAPABILITIES & CAP_TEXT) == 0:
            return INVALID_INPUT
        var count = external_call["moxi_text_size", Int32]()
        if count < 0 or count > MAX_TEXT_BYTES:
            return INVALID_INPUT
        try:
            event.text = input_text()
        except:
            return INVALID_INPUT
    else:
        return INVALID_INPUT
    return dispatch(ptr[], event)

@export
def moxi_render(handle: Int64) abi("C") -> Int32:
    var address = resolve(handle)
    if address == 0:
        return INVALID_HANDLE
    var ptr = StatePointer(unsafe_from_address=Int(address))
    try:
        var controls = project(ptr[].app)
        var renderer = SvgSceneRenderer(Int(ptr[].app.root_bounds.width), Int(ptr[].app.root_bounds.height))
        renderer.render_scene(controls)
        var svg = renderer.markup()
        var markup = svg.as_c_string_span()
        external_call["moxi_svg", NoneType](handle, markup.ptr(), Int64(svg.byte_length()))
        var snapshot = ptr[].app.accessibility()
        for i in range(snapshot.count()):
            var node = snapshot.node(i)
            var label = node.label.as_c_string_span()
            var value = node.value.as_c_string_span()
            external_call["moxi_semantic", NoneType](handle, Int32(node.id), Int32(node.parent_id), Int32(node.role), label.ptr(), Int64(node.label.byte_length()), value.ptr(), Int64(node.value.byte_length()), node.bounds.x, node.bounds.y, node.bounds.width, node.bounds.height, Int32(node.enabled), Int32(node.focused), Int32(node.selected), Int32(node.actions))
        ptr[].app.clear_invalidation()
        return OK
    except:
        return INVALID_INPUT
