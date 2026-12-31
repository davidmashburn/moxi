"""Two offline artists, one cubic wing. Run with no arguments or path / knot."""

from std.sys import argv
from std.time import perf_counter_ns
from moxi_vector.bezier import BezierKnot, BezierPath, decode_bezier, encode_bezier
from moxi_vector.studio import plain_svg
from ymo.doc import Doc
from moth import project_moth, read_moth


comptime PATH = "path"
comptime KNOT = "knot"
comptime ROOT = "ink.upper-left"
comptime TIP = 1
comptime BEND = 2
comptime TRIALS = 100


def key(index: Int) raises -> String:
    # These names are scoped to one verified four-knot base. No insertions.
    if index == TIP:
        return "tip"
    if index == BEND:
        return "bend"
    raise Error("Unexpected wing node")


def translated(var k: BezierKnot, dx: Float64, dy: Float64) -> BezierKnot:
    k.x += dx
    k.y += dy
    k.in_x += dx
    k.in_y += dy
    k.out_x += dx
    k.out_y += dy
    return k


def shorter_handles(var k: BezierKnot) -> BezierKnot:
    # Keep both tangents on the same line through the original anchor.
    k.in_x = (k.in_x + k.x) / 2
    k.in_y = (k.in_y + k.y) / 2
    k.out_x = (k.out_x + k.x) / 2
    k.out_y = (k.out_y + k.y) / 2
    return k


def artist(svg: String, client: Int, mode: String, index: Int, after: BezierKnot) raises -> Doc:
    var drawing = read_moth(svg)
    if not drawing.studio.edit_knot(0, index, after):
        raise Error("Ink rejected local reshaping")
    ref wing = drawing.studio.curves[Int(drawing.studio.marks[0].curve)]
    var peer = Doc(client, ROOT, "map")
    if mode == PATH:
        peer.map_set_bytes(PATH, encode_bezier(wing))
    else:
        var node = BezierPath()
        node.append_knot(wing.knot(index))
        peer.map_set_bytes(key(index), encode_bezier(node))
    return peer^


def project(svg: String, peer: Doc, mode: String) raises -> String:
    var d = read_moth(svg)
    var row = Int(d.studio.marks[0].curve)
    if mode == PATH:
        var path = decode_bezier(peer.map_get_bytes(PATH))
        if not path.closed or path.even_odd or path.count() != 4:
            raise Error("Unexpected wing topology")
        for i in range(path.count()):
            var after = path.knot(i)
            if after != d.studio.curves[row].knot(i):
                if not d.studio.edit_knot(0, i, after):
                    raise Error("Invalid whole-path projection")
    else:
        for i in range(TIP, BEND + 1):
            if peer.map_has(key(i)):
                var node = decode_bezier(peer.map_get_bytes(key(i)))
                if node.count() != 1 or not d.studio.edit_knot(0, i, node.knot(0)):
                    raise Error("Invalid knot projection")
    return plain_svg(d.studio, d.width, d.height)


def check(svg: String, output: String, tip: BezierKnot, bend: BezierKnot) raises:
    # Check the reopened Ink object, including every handle. Reversing only
    # the expected changes must recover the entire canonical drawing.
    var base = read_moth(svg)
    var result = read_moth(output)
    ref original = base.studio.curves[Int(base.studio.marks[0].curve)]
    var row = Int(result.studio.marks[0].curve)
    for i in range(4):
        var expected = original.knot(i)
        if i == TIP:
            expected = tip
        elif i == BEND:
            expected = bend
        if result.studio.curves[row].knot(i) != expected:
            raise Error("Lost or mixed control points")
        if expected != original.knot(i):
            if not result.studio.edit_knot(0, i, original.knot(i)):
                raise Error("Could not restore changed node")
    if plain_svg(result.studio, result.width, result.height) != plain_svg(base.studio, base.width, base.height):
        raise Error("Unrelated drawing data changed")


def apply_ns(local: List[UInt8], remote: List[UInt8]) raises -> Int:
    # Fresh receivers start with A's write. Time just B's arrival.
    var total = 0
    for i in range(TRIALS + 1):
        var receiver = Doc(3, ROOT, "map")
        receiver.apply_update(local)
        var start = perf_counter_ns()
        receiver.apply_update(remote)
        var elapsed = Int(perf_counter_ns() - start)
        if i:
            total += elapsed
    return total // TRIALS


def trial(svg: String, mode: String, same: Bool, a_id: Int) raises:
    var base = read_moth(svg)
    ref wing = base.studio.curves[Int(base.studio.marks[0].curve)]
    var tip = wing.knot(TIP)
    var bend = wing.knot(BEND)
    var a_edit = translated(tip, -12.5, -31.25)
    var b_edit = shorter_handles(tip) if same else translated(bend, -27.75, 14.5)
    var a = artist(svg, a_id, mode, TIP, a_edit)
    var b = artist(svg, 3 - a_id, mode, TIP if same else BEND, b_edit)
    var first = a.encode_update()
    var second = b.encode_update()
    a.apply_update(second)
    b.apply_update(first)
    var output = project(svg, a, mode)
    if output != project(svg, b, mode):
        raise Error("Opposite delivery orders diverged")
    var independent = mode == KNOT and not same
    var keep_a = independent or a_id == 2
    var keep_b = independent or a_id == 1
    var expected_tip = a_edit if keep_a else (b_edit if same else tip)
    var expected_bend = b_edit if keep_b and not same else bend
    check(svg, output, expected_tip, expected_bend)
    print(mode, "same" if same else "separate", "A id", a_id,
          "kept", "AB" if independent else ("A" if keep_a else "B"),
          "bytes A/B/merged", len(first), len(second), len(a.encode_update()),
          "mean apply ns", apply_ns(first, second))


def main() raises:
    var args = argv()
    if len(args) > 2 or (len(args) == 2 and args[1] != PATH and args[1] != KNOT):
        raise Error("Expected path or knot")
    with open("examples/vector_editor/fixtures/moth.svg", "r") as f:
        var svg = f.read()
        # Verify both cubic contours before using fixed node identities.
        _ = project_moth(svg, 0xE69D23, 0xE69D23)
        for mode in [PATH, KNOT]:
            if len(args) == 1 or mode == args[1]:
                for same in [False, True]:
                    for a_id in range(1, 3):
                        trial(svg, mode, same, a_id)
