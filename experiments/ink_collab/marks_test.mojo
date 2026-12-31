"""Concurrent finished freehand marks on a locked local underlay."""

from std.testing import assert_equal, assert_true, assert_false
from moxi.canvas_renderer import CanvasSceneRenderer
from moxi.geometry import Point, Rect
from moxi.scene import Scene
from moxi.scene_path import ScenePath
from moxi.style import Color
from moxi_vector.archive import encode_archive, decode_archive, encode_mark
from moxi_vector.ink import InkSample, InkBrush, InkVertex, ink_vertex, ink_quad
from moxi_vector.studio import Studio, Mark, LayerStyle
from ymo.binary import bytes_equal
from ymo.doc import Doc
from marks import ROOT, Strokes


comptime RED = 0xDB413AFF
comptime BLUE = 0x2262DAFF
comptime GREEN = 0x129252FF
comptime LOW = 41
comptime HIGH = 72
comptime SIDE = 64
comptime BLOB = "layer"


def _stroke(rgba: Int) -> Mark:
    var points = List[InkVertex]()
    var brush = InkBrush(18, 2)
    # Two bent strokes and a diagonal. All pass through the center.
    for i in range(3):
        var t = Float64(8 + 24 * i)
        var u = Float64(32 + 3 * i * (i - 1))
        var x = u if rgba == BLUE else t
        var y = u if rgba == RED else t
        points.append(ink_vertex(InkSample(i, x, y, Float64(i + 1) / 4), brush))
    return Mark(points^, UInt32(rgba))


def _locked() -> Mark:
    return Mark([InkVertex(3, 3, 4), InkVertex(61, 3, 4)], 0x333333FF)


def _point(v: InkVertex) -> Point:
    return Point(Float32(v.x), Float32(v.y))


@no_inline
def _render(book: Studio) raises -> List[UInt8]:
    var scene = Scene()
    var clear = Color(0, 0, 0, 0)
    var id = 0
    for slot in range(len(book.marks)):
        ref mark = book.marks[slot]
        var c = mark.color
        var fill = Color(Float32(c >> 24) / 255, Float32((c >> 16) & 255) / 255,
                         Float32((c >> 8) & 255) / 255, 1)
        for i in range(1, len(mark.points)):
            var q = ink_quad(mark.points[i - 1], mark.points[i])
            var path = ScenePath()
            path.move_to(_point(q.a))
            path.line_to(_point(q.b))
            path.line_to(_point(q.c))
            path.line_to(_point(q.d))
            path.close()
            id += 1
            scene.append_typed_path(id, path, fill, clear, 0)
        for v in mark.points:
            var r = Float32(v.width) / 2
            id += 1
            scene.append_rounded_rect(id, Rect(Float32(v.x) - r, Float32(v.y) - r,
                                              2 * r, 2 * r), fill, r)
    var renderer = CanvasSceneRenderer(SIDE, SIDE)
    renderer.render_scene(scene)
    assert_equal(renderer.error_count(), 0)
    assert_equal(renderer.fallback_count, 0)
    return renderer.rgba_bytes()


@no_inline
def _check(peer: Strokes, order: List[Int]) raises -> List[UInt8]:
    var base = Studio()
    base.append_mark(_locked())
    assert_true(base.change_layer(0, LayerStyle(True, True, 100)))
    var book = peer.project(base^)
    assert_equal(len(book.marks), len(order) + 1)
    assert_equal(len(book.layers), 2)
    assert_true(book.layers[0].style.locked)
    assert_equal(book.marks[0].layer, 0)
    var edit = InkVertex(8.5, 9, 7)
    assert_false(book.edit_point(0, 0, edit))
    assert_true(bytes_equal(encode_mark(book.marks[0]), encode_mark(_locked())))
    for i in range(len(order)):
        ref stroke = book.marks[i + 1]
        assert_true(book.can_touch(i + 1))
        assert_true(bytes_equal(encode_mark(stroke), encode_mark(_stroke(order[i]))))
        for j in range(3):
            assert_equal((stroke.points[j].width - 2) / 16, Float64(j + 1) / 4)
    var pixels = _render(book)
    assert_equal(len(pixels), SIDE * SIDE * 4)
    var mid = 4 * (SIDE // 2 * SIDE + SIDE // 2)
    for i in range(4):
        assert_equal(Int(pixels[mid + i]), (order[len(order) - 1] >> (24 - 8 * i)) & 255)
    # Local editability probe on disposable projection only.
    for i in range(len(order)):
        assert_true(book.edit_point(i + 1, 0, edit))
    return pixels^


@no_inline
def _blob(first: Int, second: Int) raises:
    var a = Doc(LOW, ROOT, "map")
    var b = Doc(HIGH, ROOT, "map")
    var x = Studio()
    var y = Studio()
    x.append_mark(_stroke(first))
    y.append_mark(_stroke(second))
    a.map_set_bytes(BLOB, encode_archive(x, SIDE, SIDE))
    b.map_set_bytes(BLOB, encode_archive(y, SIDE, SIDE))
    var old = a.encode_update()
    a.apply_update(b.encode_update(), "peer")
    b.apply_update(old, "peer")
    assert_true(bytes_equal(a.map_get_bytes(BLOB), b.map_get_bytes(BLOB)))
    var winner = decode_archive(a.map_get_bytes(BLOB))
    assert_equal(len(winner.marks), 1)
    assert_true(bytes_equal(encode_mark(winner.marks[0]), encode_mark(_stroke(second))))
    print("blob winner", second, "marks", len(winner.marks), "bytes", len(a.encode_update()))


@no_inline
def _agree(a: Strokes, b: Strokes, late: Strokes, order: List[Int]) raises -> List[UInt8]:
    var pixels = _check(a, order)
    assert_true(bytes_equal(pixels, _check(b, order)))
    assert_true(bytes_equal(pixels, _check(late, order)))
    return pixels^


@no_inline
def _trial(first: Int, second: Int) raises -> List[UInt8]:
    _blob(first, second)
    var a = Strokes(LOW)
    var b = Strokes(HIGH)
    a.append(_stroke(first))
    b.append(_stroke(second))
    var left = a.update()
    var right = b.update()
    a.receive(right)
    b.receive(left)
    a.receive(right)
    b.receive(left)
    var pair = a.update()
    var late = Strokes(103)
    late.receive(pair)
    late.undo()  # Remote history must not be adopted.
    var overlap = _agree(a, b, late, [first, second])
    print("array first", first, "top", second, "marks 2 bytes", len(pair))
    # The lower writer has now seen both. Sorting by author puts green underneath.
    a.append(_stroke(GREEN))
    var triple = a.update()
    b.receive(triple)
    late.receive(triple)
    late.receive(left)
    _ = _agree(a, b, late, [first, second, GREEN])
    b.undo()
    a.receive(b.update())
    late.receive(b.update())
    late.receive(triple)
    b.receive(right)
    _ = _agree(a, b, late, [first, GREEN])
    b.redo()
    a.receive(b.update())
    late.receive(b.update())
    _ = _agree(a, b, late, [first, second, GREEN])
    a.undo()
    b.receive(a.update())
    late.receive(a.update())
    _ = _agree(a, b, late, [first, second])
    a.undo()
    b.receive(a.update())
    late.receive(a.update())
    late.receive(left)
    _ = _agree(a, b, late, [second])
    a.redo()
    b.receive(a.update())
    late.receive(a.update())
    _ = _agree(a, b, late, [first, second])
    a.redo()
    b.receive(a.update())
    late.receive(a.update())
    late.receive(pair)
    _ = _agree(a, b, late, [first, second, GREEN])
    return overlap^


def main() raises:
    var blue_top = _trial(RED, BLUE)
    var red_top = _trial(BLUE, RED)
    var changed = 0
    for i in range(0, len(blue_top), 4):
        if blue_top[i] != red_top[i]:
            changed += 1
    assert_true(changed > 0)
    print("PASS 2 client orders x 8 checkpoints x 3 replicas, overlap pixels changed", changed)
