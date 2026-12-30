"""Small local preferences for hosted apps. A missing key reads as empty.

Keep durable user work in documents. Values are app-scoped, are not secret,
and can be evicted by the host. An empty write clears the key.
"""
from std.ffi import external_call

comptime _DAMAGED = -2
comptime KEYS = 32
comptime LIMIT = 256


# A separate tier for optional, replaceable presets. Never load all slots
# on startup or in the drawing loop. Keep normal reads small.
comptime PRESETS = 4
comptime PRESET_LIMIT = 64*1024
comptime _PRESET_BASE = 64


def preference_checksum(data: List[UInt8], size: Int) -> UInt32:
    """FNV-1a corruption check over the payload preceding a record trailer."""
    assert 0 <= size <= len(data)
    var value = UInt32(2166136261)
    for i in range(size):
        value = (value ^ UInt32(data[i]))*16777619
    return value


def read_preset(slot: Int) raises -> List[UInt8]:
    if not 0 <= slot < PRESETS:
        raise Error("Invalid preset slot")
    return _read(_PRESET_BASE+slot,PRESET_LIMIT)


def write_preset(slot: Int, data: List[UInt8]) raises:
    if not 0 <= slot < PRESETS or len(data) > PRESET_LIMIT:
        raise Error("Invalid preset")
    _write(_PRESET_BASE+slot,data)


def read(key: Int) raises -> List[UInt8]:
    if not 0 <= key < KEYS:
        raise Error("Invalid preference key")
    return _read(key,LIMIT)


def inspect(key: Int) raises -> Optional[List[UInt8]]:
    """Empty for absent, None for malformed, raises if storage failed."""
    if not 0 <= key < KEYS:
        raise Error("Invalid preference key")
    return _inspect(key,LIMIT)


def _read(key: Int, limit: Int) raises -> List[UInt8]:
    var value = _inspect(key,limit)
    if not value:
        raise Error("Malformed preference")
    return value.take()


def _inspect(key: Int, limit: Int) raises -> Optional[List[UInt8]]:
    var buffer = List[UInt8](length=limit,fill=0)
    var n = Int(external_call["moxi_host_preference_read",Int32](
        Int32(key),buffer.unsafe_ptr(),Int32(limit)))
    if n == _DAMAGED:
        return None
    if not 0 <= n <= limit:
        raise Error("Cannot read preference")
    var result = List[UInt8](capacity=n)
    for i in range(n):
        result.append(buffer[i])
    return result^


def write(key: Int, data: List[UInt8]) raises:
    if not 0 <= key < KEYS or len(data) > LIMIT:
        raise Error("Invalid preference")
    _write(key,data)


def _write(key: Int, data: List[UInt8]) raises:
    if not external_call["moxi_host_preference_write",Int32](
            Int32(key),data.unsafe_ptr(),Int32(len(data))):
        raise Error("Cannot save preference")
