"""Portable typed session and filesystem failure contracts; no native host."""

from std.collections import List, Optional, Set
from std.ffi import external_call
from std.math import inf
from std.os import getuid, listdir, mkdir
from std.os.path import exists
from temporary_files import check_in_temporary_directory
from std.testing import assert_equal, assert_true

from moxi.session_file import (
    SessionFile, SessionState, SessionValue, session_decode, session_encode,
)


struct Mode(SessionValue, ImplicitlyCopyable, Equatable):
    """An enum codec deliberately lacking a zero-argument constructor."""
    var value: Int

    def __init__(out self, value: Int):
        self.value = value

    def to_session_json(self) raises -> String:
        if self.value == 0:
            return session_encode(String("IDLE"))
        if self.value == 1:
            return session_encode(String("ACTIVE"))
        raise Error("Unknown mode")

    @staticmethod
    def from_session_json(source: String) raises -> Self:
        var name = session_decode[String](source)
        if name == "IDLE":
            return Self(0)
        if name == "ACTIVE":
            return Self(1)
        raise Error("Unknown mode")


struct Point(SessionState, ImplicitlyCopyable, Equatable):
    var x: Float64
    var label: String

    def __init__(out self):
        self.x = 0
        self.label = "origin"

    def validate(self) raises:
        if self.x < 0:
            raise Error("x must be nonnegative")


struct State(SessionState):
    var count: Int
    var active: Bool
    var mode: Mode
    var points: List[Point]
    var slots: Set[String]
    var note: Optional[String]
    var empty: NoneType

    def __init__(out self):
        self.count = 3
        self.active = False
        self.mode = Mode(0)
        self.points = List[Point]()
        self.slots = Set[String]()
        self.slots.add("FIRST")
        self.note = Optional[String](String("new field"))
        self.empty = None

    def validate(self) raises:
        if self.count < len(self.points):
            raise Error("count must cover all points")


struct CustomState(SessionState, SessionValue, ImplicitlyCopyable):
    """Top-level codecs may project to an unrelated stable wire shape."""
    var value: Int

    def __init__(out self):
        self.value = 7

    def validate(self) raises:
        if self.value < 0:
            raise Error("Expected a nonnegative custom state")

    def to_session_json(self) raises -> String:
        return session_encode(self.value)

    @staticmethod
    def from_session_json(source: String) raises -> Self:
        var result = Self()
        result.value = session_decode[Int](source)
        return result


struct WrappedPoint(Defaultable, ImplicitlyCopyable):
    var point: Point

    def __init__(out self):
        self.point = Point()
        self.point.x = -1


struct NestedDefaults(SessionState):
    var custom: CustomState
    var rows: List[Optional[WrappedPoint]]
    var origin: Point
    var mode: Mode

    def __init__(out self):
        self.custom = CustomState()
        self.custom.value = -1
        self.rows = List[Optional[WrappedPoint]]()
        self.rows.append(Optional[WrappedPoint]())
        self.rows.append(Optional[WrappedPoint](WrappedPoint()))
        self.origin = Point()
        self.origin.x = 4
        self.mode = Mode(2)  # Cannot encode this value. Reads must still work.


struct IntegerState(SessionState, ImplicitlyCopyable):
    var narrow: Int8
    var wide: UInt64

    def __init__(out self):
        self.narrow = -128
        self.wide = 18446744073709551615


def _write(path: String, source: String) raises:
    with open(path, "w") as file:
        file.write(source)


def _read(path: String) raises -> String:
    with open(path, "r") as file:
        return file.read()


def _reject(source: String) raises:
    var rejected = False
    try:
        _ = session_decode[State](source)
    except:
        rejected = True
    assert_true(rejected, String("Accepted invalid session: ", source))


def _codec_contract() raises:
    var state = State()
    state.count = 8
    state.active = True
    state.mode = Mode(1)
    var point = Point()
    point.x = 0.125
    point.label = String("日本😀 ", chr(34), chr(92), chr(10), chr(0))
    state.points.append(point)
    state.slots.add("SECOND")
    state.note = Optional[String]()
    var encoded = session_encode(state)
    var decoded = session_decode[State](encoded)
    assert_equal(decoded.count, 8)
    assert_equal(decoded.active, True)
    assert_true(decoded.mode == Mode(1))
    assert_true(decoded.points[0] == point)
    assert_equal(decoded.slots, state.slots)
    assert_true(not decoded.note)
    assert_true(encoded.find("\"ACTIVE\"") >= 0)
    assert_true(encoded.find("null") >= 0)

    var escaped = session_decode[String](String(
        chr(34), chr(92), "u65e5", chr(92), "u672c", chr(92), "ud83d", chr(92), "ude00", chr(34),
    ))
    assert_equal(escaped, String("日本😀"))
    assert_equal(session_decode[Int]("-9223372036854775808"), -9223372036854775808)
    assert_equal(session_decode[Int]("9223372036854775807"), 9223372036854775807)
    assert_equal(session_decode[Float64]("1e2"), Float64(100))
    assert_equal(session_decode[Float32]("-2.5"), Float32(-2.5))
    assert_true(session_decode[Mode]("  \"ACTIVE\"  ") == Mode(1))
    var modes = session_decode[List[Mode]]("[\"IDLE\",\"ACTIVE\"]")
    assert_equal(len(modes), 2)
    assert_true(modes[1] == Mode(1))

    var defaults = session_decode[State]("{\"points\":[{\"x\":2,\"retired\":[]}],\"retired\":{\"x\":true}}")
    assert_equal(defaults.count, 3)
    assert_equal(defaults.points[0].x, Float64(2))
    assert_equal(defaults.points[0].label, String("origin"))
    assert_equal(defaults.note.value(), String("new field"))
    defaults.slots.add("SECOND")
    assert_equal(len(session_decode[State]("{}").slots), 1)

    for source in [
        "", "{", "[]", "null", "{\"count\":true}", "{\"active\":1}",
        "{\"count\":1.0}", "{\"count\":9223372036854775808}",
        "{\"count\":-9223372036854775809}", "{\"count\":01}",
        "{\"count\":1e2}", "{\"points\":{}}", "{\"points\":[{\"x\":true}]}",
        "{\"points\":[{\"x\":-1}]}", "{\"points\":[{\"x\":NaN}]}",
        "{\"points\":[{\"x\":1e400}]}", "{\"count\":0,\"points\":[{}]}",
        "{\"mode\":\"retired\"}", "{\"slots\":[\"FIRST\",\"FIRST\"]}",
        "{\"note\":2}", "{\"empty\":false}", "{\"count\":2,\"count\":3}",
        "{\"retired\":{\"a\":0,\"a\":1}}", "{\"retired\":[{\"a\":0,\"a\":1}]}",
        "{\"retired\":{\"a\":1,\"\\u0061\":2}}", "{}null", "{\"count\":2,}",
        "{\"points\":[{},]}", "{\"retired\":1e}", "{\"retired\":+2}",
        "{\"retired\":\"\\ud800\"}", "{\"retired\":\"\\udc00\"}",
        "{\"retired\":\"\\ud800 \\udc00\"}",
    ]:
        _reject(source)

    var custom = session_decode[CustomState]("9")
    assert_equal(custom.value, 9)
    assert_equal(session_encode(custom), String("9"))
    var rejected = False
    try:
        _ = session_decode[CustomState]("-1")
    except:
        rejected = True
    assert_true(rejected)


def _integer_contract() raises:
    var encoded = session_encode(IntegerState())
    assert_true(encoded.find("18446744073709551615") >= 0)
    var decoded = session_decode[IntegerState](encoded)
    assert_equal(decoded.narrow, Int8(-128))
    assert_equal(decoded.wide, UInt64(18446744073709551615))
    assert_equal(session_decode[Int8]("127"), Int8(127))
    assert_equal(session_decode[UInt64]("0"), UInt64(0))
    for source in ["-129", "128", "1.0", "1e1", "true"]:
        var rejected = False
        try:
            _ = session_decode[Int8](source)
        except:
            rejected = True
        assert_true(rejected)
    for source in ["-1", "18446744073709551616", "1.0", "1e1", "true"]:
        var rejected = False
        try:
            _ = session_decode[UInt64](source)
        except:
            rejected = True
        assert_true(rejected)


def _nested_defaults_contract(root: String) raises:
    var file = SessionFile[NestedDefaults](root + "/nested.json")
    # Supplied values replace invalid defaults. Keep the enclosing record's
    # valid defaults and ignore unknown keys without encoding the result.
    _write(file.path, '{"custom":1,"rows":[{"point":{"x":2}}],"future":true}')
    var live = file.load()
    assert_equal(live.origin.x, Float64(4))
    assert_equal(live.mode.value, 2)
    for source in ['{"rows":[]}', '{"custom":2}', '{"custom":2,"rows":[{}]}']:
        _write(file.path, source)
        var message = String()
        try:
            _ = file.restore(live)
        except error:
            message = String(error)
        if source == '{"rows":[]}':
            assert_equal(message, String("Expected a nonnegative custom state"))
        else:
            assert_equal(message, String("x must be nonnegative"))
        assert_equal(live.custom.value, 1)
        assert_equal(live.rows[0].value().point.x, Float64(2))
        assert_equal(_read(file.path), source)


struct NestedNote(SessionState):
    var note: Optional[Optional[Int]]

    def __init__(out self):
        self.note = Optional[Optional[Int]](Optional[Int]())


struct NullValue(SessionValue, ImplicitlyCopyable):
    var malformed: Bool

    def __init__(out self, malformed: Bool = False):
        self.malformed = malformed

    def to_session_json(self) raises -> String:
        return "nullx" if self.malformed else " \r\nnull\t"

    @staticmethod
    def from_session_json(source: String) raises -> Self:
        return Self()


def _optional_contract(root: String) raises:
    var file = SessionFile[NestedNote](root + "/nested/note.json")
    var original = session_decode[NestedNote]('{"note":7}')
    file.save(original)
    var before = _read(file.path)
    assert_equal(file.load().note.value().value(), 7)

    # Missing uses the constructor default. Explicit null clears the outer layer.
    var pending = session_decode[NestedNote]("{}")
    assert_true(Bool(pending.note))
    assert_true(not pending.note.value())
    var rejected = False
    try:
        file.save(pending)
    except error:
        rejected = String(error).find("present Optional") >= 0
    assert_true(rejected)
    assert_equal(_read(file.path), before)
    assert_equal(len(listdir(root + "/nested")), 1)
    assert_equal(file.load().note.value().value(), 7)

    var empty = session_decode[NestedNote]('{"note":null}')
    assert_true(not empty.note)
    file.save(empty)
    assert_true(not file.load().note)
    file.save(original)
    assert_equal(file.load().note.value().value(), 7)

    # The same ambiguity can arise from a custom codec, even with whitespace.
    assert_equal(session_encode(NullValue()), " \r\nnull\t")
    rejected = False
    try:
        _ = session_encode(Optional[NullValue](NullValue()))
    except error:
        rejected = String(error).find("present Optional") >= 0
    assert_true(rejected)
    rejected = False
    try:
        _ = session_encode(Optional[NullValue](NullValue(True)))
    except error:
        rejected = String(error).find("Trailing data") >= 0
    assert_true(rejected)
    assert_equal(session_encode(Optional[String](String("null"))), '"null"')


def _file_contract(root: String) raises:
    var missing_parent = root + "/missing"
    var file = SessionFile[State](missing_parent + "/session.json")
    var state = State()
    state.count = 12
    assert_true(not file.restore(state))
    assert_equal(state.count, 12)
    assert_equal(file.load().count, 3)
    assert_true(not exists(missing_parent))

    file.save(state)
    state.count = 5
    assert_true(file.restore(state))
    assert_equal(state.count, 12)
    state.count = 9
    file.save(state)
    assert_equal(file.load().count, 9)
    assert_equal(len(listdir(missing_parent)), 1)

    for invalid in ["{", "{\"count\":false}", "{\"count\":0,\"points\":[{}]}"]:
        _write(file.path, invalid)
        var before = session_encode(state)
        var rejected = False
        try:
            _ = file.restore(state)
        except:
            rejected = True
        assert_true(rejected)
        assert_equal(session_encode(state), before)
        assert_equal(_read(file.path), invalid)

    file.save(state)
    var previous = _read(file.path)
    var invalid_state = state.copy()
    var point = Point()
    point.x = inf[DType.float64]()
    invalid_state.points.append(point)
    var rejected = False
    try:
        file.save(invalid_state)
    except:
        rejected = True
    assert_true(rejected)
    assert_equal(_read(file.path), previous)
    invalid_state.points[0].x = 1
    invalid_state.count = 0
    rejected = False
    try:
        file.save(invalid_state)
    except:
        rejected = True
    assert_true(rejected)
    assert_equal(_read(file.path), previous)
    assert_equal(len(listdir(missing_parent)), 1)

    var malformed_utf8: List[UInt8] = [123, 34, 120, 34, 58, 34, 195, 40, 34, 125]
    with open(file.path, "w") as output:
        output.write_bytes(malformed_utf8[:])
    rejected = False
    try:
        _ = file.restore(state)
    except:
        rejected = True
    assert_true(rejected)
    assert_equal(state.count, 9)

    # ENOTDIR is an I/O failure, rather than the missing-session path.
    var invalid_path = SessionFile[State](file.path + "/child.json")
    rejected = False
    try:
        _ = invalid_path.restore(state)
    except:
        rejected = True
    assert_true(rejected)
    assert_equal(state.count, 9)

    file.save(state)
    if getuid() != 0:
        var path = file.path
        assert_equal(external_call["chmod", Int32](path.as_c_string_span().ptr(), UInt32(0)), Int32(0))
        rejected = False
        try:
            _ = file.restore(state)
        except:
            rejected = True
        assert_equal(external_call["chmod", Int32](path.as_c_string_span().ptr(), UInt32(0o600)), Int32(0))
        assert_true(rejected)
        assert_equal(state.count, 9)

    # An existing directory forces rename to fail after the sibling is written.
    var blocked = root + "/blocked"
    mkdir(blocked)
    _write(blocked + "/sentinel", "keep")
    var bad_file = SessionFile[State](blocked)
    var siblings = len(listdir(root))
    rejected = False
    try:
        bad_file.save(state)
    except:
        rejected = True
    assert_true(rejected)
    assert_equal(_read(blocked + "/sentinel"), String("keep"))
    assert_equal(len(listdir(root)), siblings)

    var custom_file = SessionFile[CustomState](root + "/custom.json")
    var custom = CustomState()
    custom_file.save(custom)
    assert_equal(custom_file.load().value, 7)


def _large_unicode_contract(root: String) raises:
    var text = String("plain é日本😀")
    while len(text.as_bytes()) <= 1048576:
        var previous = text
        text += previous
    var state = State()
    state.note = Optional[String](text)
    var encoded = session_encode(state)
    var decoded = session_decode[State](encoded)
    assert_equal(decoded.note.value(), text)
    var file = SessionFile[State](root + "/large.json")
    file.save(state)
    assert_equal(file.load().note.value(), text)


def _check_files(root: String) raises:
    _nested_defaults_contract(root)
    _optional_contract(root)
    _file_contract(root)
    _large_unicode_contract(root)


def main() raises:
    _codec_contract()
    _integer_contract()
    check_in_temporary_directory(_check_files)
    print("PASS typed sessions: reflection, codecs, defaults, validation, Unicode, atomic replacement, and I/O failures")
