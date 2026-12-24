"""Typed JSON sessions with detached validation and atomic file replacement.

Put only persistent domain fields in a ``SessionState`` struct and provide a
zero-argument constructor for its defaults. Ordinary scalars, nested records,
lists, sets, and optionals use reflection. ``SessionValue`` is an explicit
escape hatch for enums or a wire schema that differs from the in-memory shape.
No native handles, component pointers, or Python runtime are retained.
"""

from std.builtin.rebind import downcast, rebind_var
from std.collections import Dict, List, Optional, Set
from std.ffi import ErrNo, external_call, get_errno
from std.math import isfinite
from std.os import makedirs
from std.os.path import dirname
from std.reflection import reflect

from ._session_integer import _format_integer, _parse_integer, is_session_integer

comptime SESSION_MAX_DEPTH = 64


trait SessionState(Copyable, Defaultable):
    """A detached persistent schema; validation must not mutate live state."""

    def validate(self) raises:
        """Override to enforce domain rules before saving or restoring."""
        pass


trait SessionValue(Movable):
    """Explicit JSON codec for enums, collections, or a custom wire shape.

    Both directions must represent a complete JSON value. Helpers validate
    JSON syntax and duplicate keys around custom codecs as well.
    """

    def to_session_json(self) raises -> String:
        ...

    @staticmethod
    def from_session_json(source: String) raises -> Self:
        ...


struct _SessionReader:
    var source: String
    var index: Int

    def __init__(out self, source: String):
        self.source = source
        self.index = 0

    def byte(self, index: Int) -> Int:
        if index < 0 or index >= len(self.source.as_bytes()):
            return -1
        return Int(self.source.as_bytes()[index])

    def peek(mut self) -> String:
        while self.byte(self.index) in (9, 10, 13, 32):
            self.index += 1
        var byte = self.byte(self.index)
        return "" if byte < 0 else chr(byte)

    def expect(mut self, glyph: String) raises:
        if self.peek() != glyph:
            raise Error("Malformed session JSON delimiter")
        self.index += 1

    def finish(mut self) raises:
        if self.peek() != "":
            raise Error("Trailing data after session JSON")

    def hex_unit(mut self) raises -> Int:
        var result = 0
        for _ in range(4):
            var byte = self.byte(self.index)
            var digit = -1
            if byte >= 48 and byte <= 57:
                digit = byte - 48
            elif byte >= 65 and byte <= 70:
                digit = byte - 65 + 10
            elif byte >= 97 and byte <= 102:
                digit = byte - 97 + 10
            if digit < 0:
                raise Error("Invalid Unicode escape in session JSON")
            result = result * 16 + digit
            self.index += 1
        return result

    def string(mut self) raises -> String:
        self.expect(chr(34))
        var result = String("")
        var run = self.index
        while self.index < len(self.source.as_bytes()):
            var byte = self.byte(self.index)
            if byte == 34 or byte == 92:
                result += String(from_utf8=self.source.as_bytes()[run:self.index])
                self.index += 1
                if byte == 34:
                    return result^
                var escape = self.byte(self.index)
                self.index += 1
                if escape == 34 or escape == 92 or escape == 47:
                    result += chr(escape)
                elif escape == 98:
                    result += chr(8)
                elif escape == 102:
                    result += chr(12)
                elif escape == 110:
                    result += chr(10)
                elif escape == 114:
                    result += chr(13)
                elif escape == 116:
                    result += chr(9)
                elif escape == 117:
                    var scalar = self.hex_unit()
                    if scalar >= 0xD800 and scalar <= 0xDBFF:
                        if self.byte(self.index) != 92 or self.byte(self.index + 1) != 117:
                            raise Error("Unpaired surrogate in session JSON")
                        self.index += 2
                        var low = self.hex_unit()
                        if low < 0xDC00 or low > 0xDFFF:
                            raise Error("Unpaired surrogate in session JSON")
                        scalar = 0x10000 + (scalar - 0xD800) * 1024 + low - 0xDC00
                    elif scalar >= 0xDC00 and scalar <= 0xDFFF:
                        raise Error("Unpaired surrogate in session JSON")
                    result += chr(scalar)
                else:
                    raise Error("Invalid escape in session JSON")
                run = self.index
            elif byte < 32:
                raise Error("Raw control character in session JSON")
            else:
                self.index += 1
        raise Error("Unterminated string in session JSON")

    def digits(mut self) raises:
        var start = self.index
        while self.byte(self.index) >= 48 and self.byte(self.index) <= 57:
            self.index += 1
        if start == self.index:
            raise Error("Expected digits in session JSON number")

    def number(mut self) raises:
        _ = self.peek()
        if self.byte(self.index) == 45:
            self.index += 1
        if self.byte(self.index) == 48:
            self.index += 1
        else:
            self.digits()
        if self.byte(self.index) == 46:
            self.index += 1
            self.digits()
        if self.byte(self.index) == 69 or self.byte(self.index) == 101:
            self.index += 1
            if self.byte(self.index) == 43 or self.byte(self.index) == 45:
                self.index += 1
            self.digits()

    def skip_value(mut self, depth: Int = 0) raises:
        if depth > SESSION_MAX_DEPTH:
            raise Error("Session JSON exceeds the nesting limit")
        var glyph = self.peek()
        if glyph == chr(34):
            _ = self.string()
        elif glyph == "{":
            self.expect("{")
            var names = Set[String]()
            if self.peek() != "}":
                while True:
                    var name = self.string()
                    if name in names:
                        raise Error(String("Duplicate session key: ", name))
                    names.add(name)
                    self.expect(":")
                    self.skip_value(depth + 1)
                    if self.peek() == "}":
                        break
                    self.expect(",")
            self.expect("}")
        elif glyph == "[":
            self.expect("[")
            if self.peek() != "]":
                while True:
                    self.skip_value(depth + 1)
                    if self.peek() == "]":
                        break
                    self.expect(",")
            self.expect("]")
        elif glyph == "t" or glyph == "f" or glyph == "n":
            var literal = String("true" if glyph == "t" else "false" if glyph == "f" else "null")
            for index in range(len(literal.as_bytes())):
                if self.byte(self.index) != Int(literal.as_bytes()[index]):
                    raise Error("Invalid literal in session JSON")
                self.index += 1
        else:
            self.number()

    def fragment(mut self) raises -> String:
        _ = self.peek()
        var start = self.index
        self.skip_value()
        return String(from_utf8=self.source.as_bytes()[start:self.index])


def _check_json(source: String) raises:
    var reader = _SessionReader(source)
    reader.skip_value()
    reader.finish()


def _record_fields(source: String) raises -> Dict[String, String]:
    var reader = _SessionReader(source)
    var result = Dict[String, String]()
    reader.expect("{")
    if reader.peek() != "}":
        while True:
            var name = reader.string()
            if name in result:
                raise Error(String("Duplicate session key: ", name))
            reader.expect(":")
            result[name] = reader.fragment()
            if reader.peek() == "}":
                break
            reader.expect(",")
    reader.expect("}")
    reader.finish()
    return result^


def _array_fragments(source: String) raises -> List[String]:
    var reader = _SessionReader(source)
    var result = List[String]()
    reader.expect("[")
    if reader.peek() != "]":
        while True:
            result.append(reader.fragment())
            if reader.peek() == "]":
                break
            reader.expect(",")
    reader.expect("]")
    reader.finish()
    return result^


def _quote(value: String) raises -> String:
    var result = String(chr(34))
    var bytes = value.as_bytes()
    var run = 0
    for index in range(len(bytes)):
        var byte = Int(bytes[index])
        if byte == 34 or byte == 92 or byte < 32:
            result += String(from_utf8=bytes[run:index])
            result += chr(92)
            if byte == 34 or byte == 92:
                result += chr(byte)
            else:
                result += "u00"
                result += chr(Int(String("0123456789abcdef").as_bytes()[byte // 16]))
                result += chr(Int(String("0123456789abcdef").as_bytes()[byte % 16]))
            run = index + 1
    result += String(from_utf8=bytes[run:])
    result += chr(34)
    return result^


def _encode[T: AnyType](value: T) raises -> String:
    comptime if conforms_to(T, SessionState):
        rebind[downcast[T, SessionState]](value).validate()
    comptime if conforms_to(T, SessionValue):
        return rebind[downcast[T, SessionValue]](value).to_session_json()
    elif T == String:
        return _quote(rebind[String](value))
    elif T == Bool:
        return "true" if rebind[Bool](value) else "false"
    elif is_session_integer[T]():
        return _format_integer(value)
    elif T == Float64:
        if not isfinite(rebind[Float64](value)):
            raise Error("Session numbers must be finite")
        return String(rebind[Float64](value))
    elif T == Float32:
        if not isfinite(rebind[Float32](value)):
            raise Error("Session numbers must be finite")
        return String(rebind[Float32](value))
    elif T == NoneType:
        return "null"
    else:
        comptime assert reflect[T].is_struct(), "Session field requires a SessionValue codec"
        var result = String("{")
        comptime names = reflect[T].field_names()
        comptime for index in range(reflect[T].field_count()):
            comptime if index > 0:
                result += ","
            result += _quote(String(materialize[names[index]]()))
            result += ":"
            result += _encode(reflect[T].field_ref[index](value))
        result += "}"
        return result^


trait _SessionContainer:
    def _validate_elements(self) raises:
        ...


def _validate_default[T: AnyType](value: T) raises:
    """Visit retained records without invoking custom codecs on a read."""
    comptime if conforms_to(T, _SessionContainer):
        rebind[downcast[T, _SessionContainer]](value)._validate_elements()
    elif not (
        conforms_to(T, SessionValue) or T == String or T == Bool
        or is_session_integer[T]() or T == Float64 or T == Float32 or T == NoneType
    ):
        comptime for index in range(reflect[T].field_count()):
            _validate_default(reflect[T].field_ref[index](value))
    comptime if conforms_to(T, SessionState):
        rebind[downcast[T, SessionState]](value).validate()


def _decode[T: Copyable & Deinitable](source: String) raises -> T:
    var result: T
    comptime if conforms_to(T, SessionValue):
        result = rebind_var[T](downcast[T, SessionValue].from_session_json(source))
    elif T == String:
        var reader = _SessionReader(source)
        result = rebind_var[T](reader.string())
        reader.finish()
    elif T == Bool:
        if source != "true" and source != "false":
            raise Error("Session field requires a boolean")
        result = rebind_var[T](source == "true")
    elif is_session_integer[T]():
        result = _parse_integer[T](source)
    elif T == Float64 or T == Float32:
        var reader = _SessionReader(source)
        reader.number()
        reader.finish()
        var number = Float64(source)
        if not isfinite(number):
            raise Error("Session field requires a finite number")
        comptime if T == Float64:
            result = rebind_var[T](number)
        else:
            var narrow = Float32(number)
            if not isfinite(narrow):
                raise Error("Session number is outside the Float32 range")
            result = rebind_var[T](narrow)
    elif T == NoneType:
        if source != "null":
            raise Error("Session field requires null")
        result = rebind_var[T](None)
    else:
        var fields = _record_fields(source)
        result = rebind_var[T](downcast[T, Defaultable & Movable]())
        comptime names = reflect[T].field_names()
        comptime types = reflect[T].field_types()
        comptime for index in range(reflect[T].field_count()):
            var name = String(materialize[names[index]]())
            if name in fields:
                comptime Field = downcast[types[index], Copyable & Deinitable]
                rebind[Field](reflect[T].field_ref[index](result)) = _decode[Field](fields[name])
            else:
                _validate_default(reflect[T].field_ref[index](result))
    comptime if conforms_to(T, SessionState):
        rebind[downcast[T, SessionState]](result).validate()
    return result^


def session_encode[T: AnyType](value: T) raises -> String:
    """Encode a typed value; custom codecs still produce strict JSON."""
    var result = _encode(value)
    _check_json(result)
    return result^


def session_decode[T: Copyable & Deinitable](source: String) raises -> T:
    """Decode off to the side, retaining constructor defaults for absent fields.

    Unknown fields are ignored after validating their JSON. Duplicate keys at
    any depth are rejected, including unknown fields. Null requires an
    Optional or NoneType; booleans are never accepted as numbers.
    """
    _check_json(source)
    var reader = _SessionReader(source)
    var fragment = reader.fragment()
    return _decode[T](fragment)


__extension List(SessionValue, _SessionContainer):
    def _validate_elements(self) raises:
        for item in self:
            _validate_default(item)

    def to_session_json(self) raises -> String:
        var result = String("[")
        for index in range(len(self)):
            if index > 0:
                result += ","
            result += _encode(self[index])
        result += "]"
        return result^

    @staticmethod
    def from_session_json(source: String) raises -> Self:
        comptime Element = downcast[Self.T, Copyable & Deinitable]
        var result = List[Element]()
        var fragments = _array_fragments(source)
        for index in range(len(fragments)):
            result.append(_decode[Element](fragments[index]))
        return rebind_var[Self](result^)


__extension Set(SessionValue, _SessionContainer):
    def _validate_elements(self) raises:
        for item in self:
            _validate_default(item)

    def to_session_json(self) raises -> String:
        var result = String("[")
        var first = True
        for item in self:
            if not first:
                result += ","
            first = False
            result += _encode(item)
        result += "]"
        return result^

    @staticmethod
    def from_session_json(source: String) raises -> Self:
        comptime Element = downcast[Self.T, KeyElement & Copyable & Deinitable]
        var result = Set[Element]()
        var fragments = _array_fragments(source)
        for index in range(len(fragments)):
            var item = _decode[Element](fragments[index])
            if item in result:
                raise Error("Session set contains duplicate members")
            result.add(item^)
        return rebind_var[Self](result^)


__extension Optional(SessionValue, _SessionContainer):
    def _validate_elements(self) raises:
        if self:
            _validate_default(self.value())

    def to_session_json(self) raises -> String:
        if self:
            var payload = _encode(self.value())
            # Only null starts with n in JSON. Decoding it would lose presence.
            var reader = _SessionReader(payload)
            if reader.peek() == "n":
                reader.skip_value()
                reader.finish()
                raise Error("A present Optional cannot encode its value as null")
            return payload^
        return "null"

    @staticmethod
    def from_session_json(source: String) raises -> Self:
        comptime Element = downcast[Self.T, Copyable & Deinitable]
        if source == "null":
            return Self()
        comptime assert conforms_to(Self, Movable)
        var result = Optional[Element](_decode[Element](source))
        return rebind_var[Self](result^)


def _check_path(path: String) raises:
    if path == "" or path.find(chr(0)) >= 0:
        raise Error("Session file requires a nonempty path without NUL")


def _atomic_write(path: String, payload: String) raises:
    """Create an exclusive sibling, check all writes, then rename once closed."""
    _check_path(path)
    var destination = path
    var parent = dirname(path)
    if parent != "":
        makedirs(parent, exist_ok=True)
    var template = String(path, ".XXXXXX")
    var temporary_bytes = List[UInt8](template.as_bytes())
    temporary_bytes.append(0)
    var descriptor = external_call["mkstemp", Int32](temporary_bytes.unsafe_ptr())
    if descriptor < 0:
        raise Error("Could not create a temporary session file")
    var temporary = String(from_utf8_lossy=temporary_bytes[:len(temporary_bytes) - 1])
    var open_descriptor = True
    try:
        var bytes = payload.as_bytes()
        var offset = 0
        while offset < len(bytes):
            var written = external_call["write", Int](
                Int(descriptor), bytes.unsafe_ptr().unsafe_offset(offset), len(bytes) - offset,
            )
            if written <= 0:
                raise Error("Could not write the complete session file")
            offset += written
        if external_call["fsync", Int32](descriptor) != 0:
            raise Error("Could not flush the session file")
        var closed = external_call["close", Int32](descriptor)
        open_descriptor = False
        if closed != 0:
            raise Error("Could not close the session file")
        if external_call["rename", Int32](
            temporary.as_c_string_span().ptr(), destination.as_c_string_span().ptr(),
        ) != 0:
            raise Error("Could not replace the session file")
    except error:
        if open_descriptor:
            _ = external_call["close", Int32](descriptor)
        _ = external_call["unlink", Int32](temporary.as_c_string_span().ptr())
        raise error


struct SessionFile[State: SessionState & Deinitable](ImplicitlyCopyable):
    """One explicitly selected typed JSON session path.

    Lifecycle policy belongs to the caller: restore once at startup and save
    snapshots when appropriate. No background writes or native resources are
    created by this value.
    """
    var path: String

    def __init__(out self, path: String):
        self.path = path

    def save(self, state: Self.State) raises:
        """Validate a detached round trip before replacing a prior save."""
        var payload = session_encode(state)
        _ = session_decode[Self.State](payload)
        _atomic_write(self.path, payload)

    def restore(self, mut state: Self.State) raises -> Bool:
        """Replace state only after complete decoding and validation.

        A missing file is a no-op and returns False. Invalid JSON, invalid
        domain values, and I/O failures raise while retaining the current
        state and saved file.
        """
        _check_path(self.path)
        var file: FileHandle
        try:
            file = open(self.path, "r")
        except error:
            if get_errno() == ErrNo.ENOENT:
                return False
            raise error
        var source: String
        with file^ as input:
            var bytes = input.read_bytes()
            source = String(from_utf8=bytes[:])
        var snapshot = session_decode[Self.State](source)
        state = snapshot^
        return True

    def load(self) raises -> Self.State:
        """Return a validated saved value, or fresh defaults for a missing file."""
        var result = Self.State()
        _ = self.restore(result)
        return result^
