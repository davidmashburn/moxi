"""Private path lifetimes, concurrent paint, and explicit recovery in Ink."""

from std.testing import assert_true, assert_false, assert_equal, assert_raises
from ymo.any import any_int, any_string
from ymo.binary import bytes_equal
from ymo.doc import Doc
from moxi_vector.svg_import import import_svg_path
from binding import BoundDrawing


comptime ROOT = "ink.identity"
comptime PAGE = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 120 120">'
comptime CURVE = "M5 5C8 12 18 12 20 5L20 20L5 20Z"
comptime GOLD = 0xE69D23
comptime TEAL = 0x168A88
comptime IRIS = 0x8657CD
comptime CORAL = 0xEF645D
comptime WING = "wing"
comptime TWIN = "duplicate"
comptime RESCUED = "recovered-wing"

# Preallocated private birth IDs in a fixed display order for this trial.
comptime OLD = "birth.101.1"
comptime COPY = "birth.101.2"
comptime NEW = "birth.101.3"
comptime RESTORED = "birth.101.4"
comptime NAME = "/name"
comptime PATH = "/path"
comptime SOURCE = "/source"
comptime ERASED = "/erased"
comptime FILL = "/fill"


def inventory() -> List[String]:
    return [COPY, OLD, NEW, RESTORED]


def live(doc: Doc, uid: String) raises -> Bool:
    return doc.map_has(uid + NAME) and not doc.map_has(uid + ERASED)


def rgb(doc: Doc, uid: String) raises -> Int:
    # Hidden records remain available to an explicit recovery operation.
    return doc.map_get(uid + FILL).number


def create(mut doc: Doc, uid: String, name: String, path: String, color: Int,
           source: String = "") raises:
    if uid not in inventory() or doc.map_has(uid + NAME):
        raise Error("Birth ID unavailable")
    for other in inventory():
        if live(doc, other) and doc.map_get(other + NAME).text == name:
            raise Error("Choose an unused public SVG ID")
    doc.map_set(uid + NAME, any_string(name))
    doc.map_set(uid + PATH, any_string(path))
    doc.map_set(uid + FILL, any_int(color))
    if source:
        doc.map_set(uid + SOURCE, any_string(source))


def duplicate(mut doc: Doc, source: String, uid: String, name: String,
              *, recover: Bool = False) raises:
    if not doc.map_has(source + NAME) or live(doc, source) == recover:
        raise Error("Expected an erased source for recovery and a live source for copy")
    var path = doc.map_get(source + PATH).text
    var color = rgb(doc, source)
    create(doc, uid, name, path, color, source)


def erase(mut doc: Doc, uid: String) raises:
    if not live(doc, uid):
        raise Error("Unknown or erased path")
    # Monotone removal flag, independent of paint. Never clear it.
    doc.map_set(uid + ERASED, any_int(1))


def paint(mut doc: Doc, uid: String, color: Int) raises:
    if not live(doc, uid) or not 0 <= color <= 0xFFFFFF:
        raise Error("Paint rejected")
    doc.map_set(uid + FILL, any_int(color))


def version(doc: Doc, uid: String) raises -> String:
    var loc = doc.store._map_rightmost(ROOT, uid + FILL)
    if loc.client_index < 0:
        raise Error("Missing fill version")
    var value = doc.store._get(loc)
    return String(value.client, "/", value.clock + value.length - 1)


@fieldwise_init
struct Proposal(Movable):
    var uid: String
    var basis: String
    var color: Int

    def apply(self, mut doc: Doc, selected: String) raises -> Bool:
        if selected != self.uid or not live(doc, self.uid):
            return False
        if version(doc, self.uid) != self.basis:
            return False
        paint(doc, self.uid, self.color)
        return True


@no_inline
def project(doc: Doc) raises -> String:
    # Only trusted fixture names and path data enter the string builder.
    var body = String(PAGE)
    for uid in inventory():
        if live(doc, uid):
            body += String('<path id="', doc.map_get(uid + NAME).text,
                           '" fill="#000000" d="', doc.map_get(uid + PATH).text, '"/>')
    var drawing = BoundDrawing.read(body + "</svg>")
    for uid in inventory():
        if live(doc, uid):
            drawing.paint(doc.map_get(uid + NAME).text, rgb(doc, uid))
    var svg = drawing.export_svg()
    if "birth." in svg or ROOT in svg:
        raise Error("Private identity leaked into SVG")
    return svg^


def verify(drawing: BoundDrawing, name: String, expected: Int) raises:
    var slot = drawing.slot(name)
    assert_equal(drawing.doc.studio.path_paint(slot).color, UInt32((expected << 8) | 255))
    var path = import_svg_path(CURVE, filled=True)
    ref book = drawing.doc.studio
    ref actual = book.curves[Int(book.marks[slot].curve)]
    assert_true(actual.closed)
    assert_equal(path.count(), actual.count())
    for i in range(path.count()):
        assert_true(path.knot(i) == actual.knot(i))


def sync(mut a: Doc, mut b: Doc) raises:
    var first = a.encode_update()
    var second = b.encode_update()
    a.apply_update(second)
    b.apply_update(first)
    a.apply_update(second)
    b.apply_update(first)
    assert_equal(project(a), project(b))


def main() raises:
    var a = Doc(101, ROOT, "map")
    create(a, OLD, WING, CURVE, GOLD)
    duplicate(a, OLD, COPY, TWIN)
    var seed = a.encode_update()
    var initial = project(a)
    var b = Doc(202, ROOT, "map")
    b.apply_update(seed)
    var stale = Proposal(OLD, version(a, OLD), CORAL)

    # Offline A erases then reuses the public name and exact visible shape.
    erase(a, OLD)
    var gap = BoundDrawing.read(project(a))
    assert_equal(len(gap.ids), 1)
    verify(gap, TWIN, GOLD)
    with assert_raises():
        create(a, OLD, WING, CURVE, GOLD)
    create(a, NEW, WING, CURVE, GOLD)
    assert_equal(initial, project(a))
    assert_false(stale.apply(a, NEW))
    assert_false(stale.apply(a, OLD))

    # B still sees the old path. Its copy must not inherit this paint.
    paint(b, OLD, TEAL)
    var offline = BoundDrawing.read(project(b))
    verify(offline, WING, TEAL)
    verify(offline, TWIN, GOLD)
    var pending = Proposal(OLD, version(b, OLD), CORAL)
    var delayed = Doc(303, ROOT, "map")
    delayed.apply_update(b.encode_update())
    paint(delayed, OLD, IRIS)
    sync(a, b)
    assert_equal(project(a), initial)
    assert_false(live(a, OLD))
    assert_equal(rgb(a, OLD), TEAL)
    assert_equal(version(a, OLD), pending.basis)
    with assert_raises():
        paint(a, OLD, CORAL)

    # Recovery can happen after reopening just the private update.
    var saved = a.encode_update()
    var reopened = Doc(404, ROOT, "map")
    reopened.apply_update(saved)
    with assert_raises():
        duplicate(reopened, OLD, RESTORED, WING, recover=True)
    duplicate(reopened, OLD, RESTORED, RESCUED, recover=True)
    assert_equal(reopened.map_get(RESTORED + SOURCE).text, OLD)
    var unchanged = reopened.encode_update()
    assert_false(pending.apply(reopened, OLD))
    assert_false(pending.apply(reopened, NEW))
    assert_false(pending.apply(reopened, RESTORED))
    assert_true(bytes_equal(unchanged, reopened.encode_update()))
    sync(reopened, b)
    var recovered = BoundDrawing.read(project(b))
    verify(recovered, WING, GOLD)
    verify(recovered, TWIN, GOLD)
    verify(recovered, RESCUED, TEAL)

    # An old peer can still deliver newer paint for the erased lifetime.
    var recovered_svg = project(reopened)
    sync(reopened, delayed)
    assert_equal(rgb(reopened, OLD), IRIS)
    assert_equal(project(reopened), recovered_svg)
    var fresh = Proposal(RESTORED, version(reopened, RESTORED), CORAL)
    assert_true(fresh.apply(reopened, RESTORED))
    assert_false(fresh.apply(reopened, RESTORED))
    sync(reopened, b)
    var final = BoundDrawing.read(project(b))
    verify(final, WING, GOLD)
    verify(final, TWIN, GOLD)
    verify(final, RESCUED, CORAL)
    print("Identity passed. Seed/merged/recovered private update bytes",
          len(seed), len(saved), len(unchanged))
    print("Identical SVG after replacement. Recovered teal. Delayed violet hidden. Fresh coral accepted.")
