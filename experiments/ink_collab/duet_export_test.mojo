"""Exercise Duet's editable snapshot through the real Ink file codec."""

from std.sys import argv
from std.testing import assert_equal, assert_false, assert_true
from moxi_vector.archive import encode_mark
from moxi_vector.drawing_svg import DrawingSvgDecoder, has_drawing_metadata
from moxi_vector.ink import InkVertex
from moxi_vector.studio import Studio, Mark, LayerStyle
from ymo.binary import bytes_equal
from duet import Duet, FIRST, SECOND, SIDE, TEAL, VIOLET, CORAL, REFLECT, ACCEPT, SYNC, UNDO
from duet_export import drawing_svg, _encode
from moth import SvgSource


def _tap() -> Mark:
    return Mark([InkVertex(31, 43, 8)], UInt32(TEAL))


def _line() -> Mark:
    return Mark([InkVertex(48.75, 123, 3.5), InkVertex(138, 19, 7)], UInt32(VIOLET))


@no_inline
def _reopen(path: String, svg: String, expected: Studio) raises:
    with open(path, "w") as f:
        f.write(svg)
    var stored = String()
    with open(path, "r") as f:
        stored = f.read()
    assert_true(stored == svg)
    assert_true(has_drawing_metadata(stored.as_bytes()[:128]))
    var reader = DrawingSvgDecoder[SvgSource](SvgSource(stored^, 0))
    while not reader.advance(4096, 4096):
        pass
    var doc = reader.take()
    assert_equal(doc.width, Float64(SIDE))
    assert_equal(doc.height, Float64(SIDE))
    ref book = doc.studio
    assert_equal(len(book.layers), len(expected.layers))
    assert_equal(book.current_layer, expected.current_layer)
    assert_equal(len(book.marks), len(expected.marks))
    assert_equal(len(book.history), 0)
    assert_equal(book.cursor, 0)
    assert_false(book.can_redo())
    for i in range(len(book.marks)):
        assert_equal(book.marks[i].layer, expected.marks[i].layer)
        assert_false(book.marks[i].hidden)
        assert_true(bytes_equal(encode_mark(book.marks[i]), encode_mark(expected.marks[i])))
        assert_true(book.edit_point(i, 0, InkVertex(300, 120, 6)))
        assert_equal(book.marks[i].points[0].x, Float64(300))
        book.undo()
        assert_true(bytes_equal(encode_mark(book.marks[i]), encode_mark(expected.marks[i])))
    print("Reopened", svg.byte_length(), "bytes,", len(book.marks), "editable strokes, fresh history.")


@no_inline
def main() raises:
    var path = String(argv()[1])
    var app = Duet()
    for artist in [-1, 2]:
        var rejected = False
        try:
            _ = drawing_svg(app, artist)
        except:
            rejected = True
        assert_true(rejected)

    app.draw(FIRST, _tap())
    var solo = drawing_svg(app, FIRST)
    assert_true("M27 43a4 4 0 1 1 8 0a4 4 0 1 1 -8 0Z" in solo)
    app.draw(SECOND, _line())
    app.act(FIRST, REFLECT, 0)
    var ticket = app.ticket(FIRST)
    assert_true(ticket > 0)
    assert_true(drawing_svg(app, FIRST) == solo)
    _reopen(path, solo, app.picture(FIRST))
    app.act(FIRST, SYNC, 0)
    app.act(FIRST, ACCEPT, ticket)
    assert_true(app.linked)
    var linked = drawing_svg(app, FIRST)
    assert_true(linked == drawing_svg(app, SECOND))

    # Independent source with just the three expected strokes. Compare the
    # entire file (payload and visible paths), including the accepted tap.
    var clean = Studio()
    assert_true(clean.change_layer(1, LayerStyle(True, False, 100)))
    var tap = _tap()
    tap.layer = 1
    clean.append_mark(tap^)
    var line = _line()
    line.layer = 1
    clean.append_mark(line^)
    clean.append_mark(Mark([InkVertex(369, 43, 8)], UInt32(CORAL), 1))
    assert_true(linked == _encode(clean))
    assert_true("M365 43a4 4 0 1 1 8 0a4 4 0 1 1 -8 0Z" in linked)

    app.act(SECOND, SYNC, 0)
    assert_false(app.linked)
    app.draw(FIRST, Mark([InkVertex(199, 321, 9)], UInt32(TEAL)))
    assert_true(drawing_svg(app, FIRST) != linked)
    app.draw(SECOND, Mark([InkVertex(74, 317, 10)], UInt32(VIOLET)))
    assert_true(drawing_svg(app, SECOND) != linked)
    app.act(SECOND, UNDO, 0)
    app.act(SECOND, REFLECT, 0)
    var pending = app.ticket(SECOND)
    assert_true(pending > 0 and app.can_redo(SECOND))
    var paused = drawing_svg(app, SECOND)
    assert_true(paused == linked)
    assert_equal(app.ticket(SECOND), pending)
    assert_true(app.can_redo(SECOND))
    _reopen(path, paused, app.picture(SECOND))
    print("Matched clean Studio. Private preview, undone stroke and offline peer edit excluded.")
