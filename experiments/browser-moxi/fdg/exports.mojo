# Appended to the common entrypoint only for the FDG module.
from graph_app import GraphTools, CANVAS

@export
def moxi_set_graph_tools(handle: Int64, mode: Int32) abi("C") -> Int32:
    var address = resolve(handle)
    if address == 0:
        return INVALID_HANDLE
    if Int(mode) < GraphTools.OVERVIEW.value or Int(mode) > GraphTools.DISPLAY.value:
        return INVALID_INPUT
    var ptr = StatePointer(unsafe_from_address=Int(address))
    ptr[].app.component.tools = GraphTools(Int(mode))
    ptr[].app.rebuild()
    return OK

# Read-only scalar inspection for parity fixtures and reproducible demo gestures.
# Node fields: x/y/vx/vy/pinned/screen-x/screen-y. App fields use index -1.
@export
def moxi_inspect(handle: Int64, index: Int32, field: Int32) abi("C") -> Float64:
    var address = resolve(handle)
    if address == 0:
        return -999999
    var ptr = StatePointer(unsafe_from_address=Int(address))
    if index == -1:
        if field == 0:
            return Float64(ptr[].app.component.selected)
        if field == 1:
            return Float64(ptr[].app.component.zoom)
        if field == 2:
            return Float64(ptr[].app.component.pan.x)
        if field == 3:
            return Float64(ptr[].app.component.pan.y)
        if field == 4:
            return Float64(Int(ptr[].app.component.graph.paused))
        if field == 5:
            return ptr[].app.component.graph.alpha
        if field == 6:
            return Float64(len(ptr[].app.component.graph.nodes))
        if field == 7:
            return Float64(len(ptr[].app.component.graph.links))
    if index < 0 or Int(index) >= len(ptr[].app.component.graph.nodes):
        return -999999
    var node = ptr[].app.component.graph.nodes[Int(index)]
    if field == 0:
        return node.x
    if field == 1:
        return node.y
    if field == 2:
        return node.vx
    if field == 3:
        return node.vy
    if field == 4:
        return Float64(Int(node.pinned))
    var screen = ptr[].app.component.screen(Int(index), ptr[].app.view.bounds_for(CANVAS))
    if field == 5:
        return Float64(screen.x)
    if field == 6:
        return Float64(screen.y)
    return -999999
