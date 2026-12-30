"""Versioned author-point metadata paired with a verified ordinary SVG path.

This is a per-mark codec, not an XML parser. The host must use a strict XML
adapter (see svg_editable_validate.py) to reject styles, transforms and extra
rendering effects on the path or its ancestors before calling recover.
Recovery regenerates and byte-compares the canonical path projection.
Metadata is base64 element text, wrapped at 76 columns, never a giant attr.
Checksums detect corruption, not maliciously reauthored/self-consistent files.
"""
from std.collections import List
from std.math import isfinite
from std.memory import bitcast
from .ink import InkVertex
from .svg_ink import svg_ink

comptime EDITABLE_SVG_NAMESPACE = "https://moxi.graphics/ns/editable-ink/1"
comptime EDITABLE_SVG_VERSION = 1
comptime EDITABLE_SVG_ENCODING = "base64-f64-le"
comptime _BASE64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
comptime _HEX = "0123456789abcdef"
comptime _MAGIC: UInt64 = 0x3149584d
comptime _FNV_OFFSET: UInt64 = 14695981039346656037
comptime _FNV_PRIME: UInt64 = 1099511628211


struct EditableSvgLimits(ImplicitlyCopyable):
    var max_points: Int
    var max_metadata_bytes: Int
    var max_fragment_bytes: Int

    def __init__(out self, max_points: Int = 4096, max_metadata_bytes: Int = 256*1024,
                 max_fragment_bytes: Int = 2*1024*1024):
        self.max_points = max_points
        self.max_metadata_bytes = max_metadata_bytes
        self.max_fragment_bytes = max_fragment_bytes

    def valid(self) -> Bool:
        return (self.max_points >= 1 and self.max_points <= 16384
                and self.max_metadata_bytes >= 32 and self.max_metadata_bytes <= 1024*1024
                and self.max_fragment_bytes >= 128 and self.max_fragment_bytes <= 8*1024*1024)


struct EditableInkMark(Movable):
    var points: List[InkVertex]
    var color: UInt32

    def __init__(out self, var points: List[InkVertex], color: UInt32):
        self.points = points^
        self.color = color


struct EditableSvgInk(Movable):
    var payload: String
    var checksum: String
    var fallback: String
    var max_fragment_bytes: Int

    def __init__(out self, var payload: String, var checksum: String,
                 var fallback: String, max_fragment_bytes: Int):
        self.payload = payload^
        self.checksum = checksum^
        self.fallback = fallback^
        self.max_fragment_bytes = max_fragment_bytes

    def prefix(self, mark_id: Int) raises -> String:
        if mark_id < 0:
            raise Error("Invalid editable SVG mark id")
        return String('<g id="moxi-ink-',mark_id,'"><metadata><moxi:ink xmlns:moxi="',
            EDITABLE_SVG_NAMESPACE,'" version="1" encoding="',EDITABLE_SVG_ENCODING,
            '" checksum="',self.checksum,'">\n',self.payload,'</moxi:ink></metadata>\n')

    def fragment(self, mark_id: Int) raises -> String:
        var prefix = self.prefix(mark_id)
        if prefix.byte_length()+self.fallback.byte_length()+5 > self.max_fragment_bytes:
            raise Error("Editable SVG fragment bound")
        return String(prefix,self.fallback,'</g>\n')


def _put(mut bytes: List[UInt8], value: UInt64, count: Int):
    for i in range(count):
        bytes.append(UInt8((value >> UInt64(8*i))&255))


def _get(bytes: List[UInt8], offset: Int, count: Int) -> UInt64:
    var result: UInt64 = 0
    for i in range(count):
        result |= UInt64(bytes[offset+i]) << UInt64(8*i)
    return result


def _checksum(bytes: List[UInt8]) -> String:
    var hash = _FNV_OFFSET
    for byte in bytes:
        hash = (hash ^ UInt64(byte))*_FNV_PRIME
    var digits = _HEX.as_bytes()
    var result = List[UInt8](capacity=16)
    for i in range(16):
        result.append(digits[Int((hash >> UInt64((15-i)*4))&15)])
    return String(from_utf8_lossy=result)


def _base64(bytes: List[UInt8], max_bytes: Int) raises -> String:
    var count = ((len(bytes)+2)//3)*4
    var size = count+(count+75)//76
    if size > max_bytes:
        raise Error("Editable SVG metadata bound")
    var result = List[UInt8](capacity=size)
    var alphabet = _BASE64.as_bytes()
    var column = 0
    var i = 0
    while i < len(bytes):
        var n = min(3,len(bytes)-i)
        var word = UInt32(bytes[i]) << 16
        if n > 1:
            word |= UInt32(bytes[i+1]) << 8
        if n > 2:
            word |= UInt32(bytes[i+2])
        for j in range(4):
            var code = UInt8(61)
            if j <= n:
                code = alphabet[Int((word >> UInt32((3-j)*6))&63)]
            result.append(code)
            column += 1
            if column == 76:
                result.append(10)
                column = 0
        i += n
    if column != 0:
        result.append(10)
    return String(from_utf8_lossy=result)


def _digit(byte: UInt8) -> Int:
    if byte >= 65 and byte <= 90:
        return Int(byte)-65
    if byte >= 97 and byte <= 122:
        return Int(byte)-97+26
    if byte >= 48 and byte <= 57:
        return Int(byte)-48+52
    if byte == 43:
        return 62
    if byte == 47:
        return 63
    return -1


def _decode(payload: String, limits: EditableSvgLimits) raises -> List[UInt8]:
    if payload.byte_length() > limits.max_metadata_bytes:
        raise Error("Editable SVG metadata bound")
    var count = 0
    var padding = 0
    for byte in payload.as_bytes():
        if byte == 10 or byte == 13 or byte == 32 or byte == 9:
            continue
        count += 1
        if byte == 61:
            padding += 1
        elif _digit(byte) < 0 or padding != 0:
            raise Error("Invalid editable SVG base64")
    if count < 24 or count%4 != 0 or padding > 2:
        raise Error("Invalid editable SVG base64 length")
    var decoded_size = count//4*3-padding
    if decoded_size > 16+24*limits.max_points:
        raise Error("Editable SVG decoded point bound")
    var result = List[UInt8](capacity=decoded_size)
    var word: UInt32 = 0
    var column = 0
    var consumed = 0
    for byte in payload.as_bytes():
        if byte == 10 or byte == 13 or byte == 32 or byte == 9:
            continue
        word <<= 6
        if byte != 61:
            word |= UInt32(_digit(byte))
        column += 1
        consumed += 1
        if column == 4:
            result.append(UInt8((word >> 16)&255))
            if len(result) < decoded_size:
                result.append(UInt8((word >> 8)&255))
            if len(result) < decoded_size:
                result.append(UInt8(word&255))
            if consumed == count and ((padding == 1 and word&255 != 0) or (padding == 2 and word&65535 != 0)):
                raise Error("Noncanonical editable SVG padding")
            word = 0
            column = 0
    return result^


def encode_editable_ink(points: List[InkVertex], color: UInt32,
                        limits: EditableSvgLimits = EditableSvgLimits()) raises -> EditableSvgInk:
    if not limits.valid() or len(points)<1 or len(points)>limits.max_points:
        raise Error("Editable SVG source bound")
    # Shared exporter performs source validation and selects identical fallback.
    var fallback = svg_ink(points,color,limits.max_fragment_bytes)
    var bytes = List[UInt8](capacity=16+24*len(points))
    _put(bytes,_MAGIC,4)
    _put(bytes,UInt64(EDITABLE_SVG_VERSION),2)
    _put(bytes,0,2)
    _put(bytes,UInt64(color),4)
    _put(bytes,UInt64(len(points)),4)
    for point in points:
        _put(bytes,bitcast[DType.uint64](point.x),8)
        _put(bytes,bitcast[DType.uint64](point.y),8)
        _put(bytes,bitcast[DType.uint64](point.width),8)
    var checksum = _checksum(bytes)
    var payload = _base64(bytes,limits.max_metadata_bytes)
    if fallback.byte_length()+payload.byte_length()+512 > limits.max_fragment_bytes:
        raise Error("Editable SVG fragment bound")
    return EditableSvgInk(payload^,checksum^,fallback^,limits.max_fragment_bytes)


def recover_editable_ink(payload: String, checksum: String, observed_fallback: String,
                         version: Int = EDITABLE_SVG_VERSION,
                         encoding: String = EDITABLE_SVG_ENCODING,
                         limits: EditableSvgLimits = EditableSvgLimits()) raises -> EditableInkMark:
    """After strict XML/ancestor validation, recover a new mark or raise.

    observed_fallback is the adapter's canonical path projection, preserving
    original attribute VALUES while ignoring ordering and path id. Any style,
    transform, extra path/effect, or unsupported ancestor must be rejected by
    that adapter, never stripped and silently trusted. No app state is mutated.
    """
    if not limits.valid() or version != EDITABLE_SVG_VERSION or encoding != EDITABLE_SVG_ENCODING:
        raise Error("Unsupported editable SVG metadata")
    if observed_fallback.byte_length() > limits.max_fragment_bytes or checksum.byte_length() != 16:
        raise Error("Editable SVG fallback/checksum bound")
    var bytes = _decode(payload,limits)
    if _checksum(bytes) != checksum:
        raise Error("Editable SVG metadata checksum mismatch")
    if len(bytes)<16 or _get(bytes,0,4) != _MAGIC or _get(bytes,4,2) != 1 or _get(bytes,6,2) != 0:
        raise Error("Invalid editable SVG payload header")
    var count = Int(_get(bytes,12,4))
    if count<1 or count>limits.max_points or len(bytes) != 16+24*count:
        raise Error("Editable SVG payload point bound")
    for i in range(count):
        var offset = 16+24*i
        var x = bitcast[DType.float64](_get(bytes,offset,8))
        var y = bitcast[DType.float64](_get(bytes,offset+8,8))
        var width = bitcast[DType.float64](_get(bytes,offset+16,8))
        if not isfinite(x) or not isfinite(y) or not isfinite(width) or abs(x)>1e12 or abs(y)>1e12 or width<0 or width>1e6:
            raise Error("Invalid editable SVG payload vertex")
    var points = List[InkVertex](capacity=count)
    for i in range(count):
        var offset = 16+24*i
        points.append(InkVertex(bitcast[DType.float64](_get(bytes,offset,8)),
            bitcast[DType.float64](_get(bytes,offset+8,8)),bitcast[DType.float64](_get(bytes,offset+16,8))))
    var color = UInt32(_get(bytes,8,4))
    var regenerated = svg_ink(points,color,limits.max_fragment_bytes)
    if regenerated != observed_fallback:
        raise Error("Editable SVG fallback changed")
    return EditableInkMark(points^,color)
