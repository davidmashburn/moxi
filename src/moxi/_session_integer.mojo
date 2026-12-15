"""Lossless JSON integer conversion for Mojo index and fixed-width types."""

from std.builtin.rebind import rebind_var
from std.sys import size_of

comptime _WIDTHS = [
    DType.int8, DType.uint8, DType.int16, DType.uint16,
    DType.int32, DType.uint32, DType.int64, DType.uint64,
]


def _dtype[T: AnyType]() -> DType:
    comptime if T == Int:
        return DType.int64 if size_of[Int]() == 8 else DType.int32
    elif T == UInt:
        return DType.uint64 if size_of[UInt]() == 8 else DType.uint32
    comptime for i in range(len(_WIDTHS)):
        comptime if T == Scalar[_WIDTHS[i]]:
            return materialize[_WIDTHS[i]]()
    return DType.bool


def is_session_integer[T: AnyType]() -> Bool:
    return _dtype[T]() != DType.bool


def _format_integer[T: AnyType](value: T) -> String:
    comptime if T == Int:
        return String(rebind[Int](value))
    elif T == UInt:
        return String(rebind[UInt](value))
    else:
        return String(rebind[Scalar[_dtype[T]()]](value))


def _parse_integer[T: Movable](source: String) raises -> T:
    """Check the target's range before accumulating each JSON digit."""
    comptime dtype = _dtype[T]()
    var bytes = source.as_bytes()
    var negative = len(bytes) > 0 and bytes[0] == 45
    var start = 1 if negative else 0
    if start == len(bytes):
        raise Error("Session field requires an integer")
    var limit = UInt64(Scalar[dtype].MAX)
    if negative:
        limit = limit + 1 if dtype.is_signed() else 0
    var magnitude: UInt64 = 0
    for i in range(start, len(bytes)):
        var char = bytes[i]
        if char < 48 or char > 57:
            raise Error("Session field requires an integer")
        var digit = UInt64(char - 48)
        if magnitude > limit // 10 or (magnitude == limit // 10 and digit > limit % 10):
            raise Error("Session integer is outside the field's range")
        magnitude = magnitude * 10 + digit
    var bits = UInt64(0) - magnitude if negative else magnitude
    comptime if T == Int:
        return rebind_var[T](Int(bits))
    elif T == UInt:
        return rebind_var[T](UInt(bits))
    else:
        return rebind_var[T](Scalar[dtype](bits))
