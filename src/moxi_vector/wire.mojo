"""Little-endian scalars used by vector archives, journals and pixel blocks.

Readers require a previously checked fixed span. Record decoders validate lengths
and resource limits before calling them. Writers append the low bytes of an
unsigned value or the exact IEEE 754 bits of a Float64.
"""
from std.memory import bitcast


def read_unsigned(data: List[UInt8], offset: Int, count: Int) -> UInt64:
    """Read a preflighted span of up to eight bytes in little-endian order."""
    debug_assert(0 <= count <= 8 and 0 <= offset <= len(data)-count, "Invalid byte span")
    var result: UInt64 = 0
    for i in range(count):
        result |= UInt64(data[offset+i]) << UInt64(i*8)
    return result


def read_float64(data: List[UInt8], offset: Int) -> Float64:
    return bitcast[DType.float64](read_unsigned(data, offset, 8))


def append_unsigned(mut data: List[UInt8], value: UInt64, count: Int):
    debug_assert(0 <= count <= 8, "Invalid unsigned byte width")
    for i in range(count):
        data.append(UInt8((value >> UInt64(i*8)) & 255))


def append_float64(mut data: List[UInt8], value: Float64):
    append_unsigned(data, bitcast[DType.uint64](value), 8)
