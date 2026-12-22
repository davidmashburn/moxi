# Appended to the shared browser entry module for P02 only.
from app import CANVAS, CELLS, MAX_EXACT, READY, FAILED

# All data crosses a bounded example-local ABI, after transport validation.
@export
def moxi_grid(handle: Int64, x: Float32, y: Float32, width: Float32, height: Float32) abi("C") -> Int32:
    var address = resolve(handle)
    if address == 0:
        return INVALID_HANDLE
    if not isfinite(x) or not isfinite(y) or not isfinite(width) or not isfinite(height) or width < 0.009 or height < 0.009 or width > 4.01 or height > 4.01:
        return INVALID_INPUT
    var ptr = StatePointer(unsafe_from_address=Int(address))
    ptr[].app.component.data_bounds = Rect(x, y, width, height)
    ptr[].app.component.counts.clear()
    return OK

@export
def moxi_count(handle: Int64, value: Int32) abi("C") -> Int32:
    var address = resolve(handle)
    if address == 0:
        return INVALID_HANDLE
    var ptr = StatePointer(unsafe_from_address=Int(address))
    if value < 0 or value > 1000000 or len(ptr[].app.component.counts) >= CELLS:
        return INVALID_INPUT
    ptr[].app.component.counts.append(Int(value))
    return OK

@export
def moxi_set_transport_status(handle: Int64, value: Int32) abi("C") -> Int32:
    var address = resolve(handle)
    if address == 0:
        return INVALID_HANDLE
    if value < READY or value > FAILED:
        return INVALID_INPUT
    var ptr = StatePointer(unsafe_from_address=Int(address))
    ptr[].app.component.status = Int(value)
    ptr[].app.rebuild()
    return OK

@export
def moxi_exact(handle: Int64, id: Int32) abi("C") -> Int32:
    var address = resolve(handle)
    if address == 0:
        return INVALID_HANDLE
    var ptr = StatePointer(unsafe_from_address=Int(address))
    if id == 0:
        ptr[].app.component.exact.clear()
    elif id > 0 and id <= 1000000 and len(ptr[].app.component.exact) < MAX_EXACT:
        ptr[].app.component.exact.append(Int(id))
    else:
        return INVALID_INPUT
    ptr[].app.rebuild()
    return OK

@export
def moxi_inspect(handle: Int64, index: Int32, field: Int32) abi("C") -> Float64:
    var address = resolve(handle)
    if address == 0:
        return -999999
    var ptr = StatePointer(unsafe_from_address=Int(address))
    var box = ptr[].app.component.camera
    if index == 1:
        box = ptr[].app.component.selection
    elif index == 2:
        box = ptr[].app.view.bounds_for(CANVAS)
    if field == 0:
        return Float64(box.x)
    if field == 1:
        return Float64(box.y)
    if field == 2:
        return Float64(box.width)
    if field == 3:
        return Float64(box.height)
    if field == 4:
        return Float64(ptr[].app.component.generation)
    if field == 5:
        return Float64(ptr[].app.component.selected_count)
    if field == 6:
        return Float64(len(ptr[].app.component.counts))
    if field == 9:
        return Float64(ptr[].app.component.selected_cell)
    if field == 8:
        return Float64(ptr[].app.component.selection_generation)
    return Float64(len(ptr[].app.component.exact))
