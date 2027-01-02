"""Verify author-curve distances independently with dense chords."""
from std.math import sqrt
from moxi_vector.anchor_set import AnchorSet
from moxi_vector.arc_length import cubic_parameter
from moxi_vector.bezier import BezierKind, BezierSegment
from moxi_vector.ink import InkVertex
from moxi_vector.point_insert import Insertion, insert_points, parameter
from moxi_vector.studio import Studio
from moxi_vector.svg_import import import_svg_path


def chords(s: BezierSegment, end: Float64) -> Float64:
    var p = s.p0
    var distance: Float64 = 0
    for j in range(1,65537):
        var q = s.at(Float64(j)*end/65536)
        distance += sqrt((p.x-q.x)**2+(p.y-q.y)**2)
        p = q
    return distance


def check(s: BezierSegment) raises:
    var reverse = BezierSegment(s.p3,s.p2,s.p1,s.p0,s.kind)
    var total = chords(s,1)
    for i in range(1,8):
        var fraction = Float64(i)/8
        var t = cubic_parameter(s,fraction)
        var backward = cubic_parameter(reverse,1-fraction)
        assert 0.0 < t < 1.0
        assert abs(chords(s,t)/total-fraction) < 2e-9
        assert abs(chords(reverse,backward)/total+fraction-1) < 2e-9


def main() raises:
    var path = import_svg_path("M0 0C0 0 0 0 80 0L80 40L80 40C80 40 80 40 80 40")
    var s = path.segment(0)
    assert s.at(parameter(s,Insertion.MIDPOINT)).x == 10
    assert abs(s.at(parameter(s,Insertion.HALF_LENGTH)).x-40) < 1e-9
    assert parameter(path.segment(1),Insertion.HALF_LENGTH) == 0.5
    assert parameter(path.segment(2),Insertion.HALF_LENGTH) == 0
    assert parameter(path.segment(3),Insertion.HALF_LENGTH) == 0
    check(s)
    var loop = import_svg_path("M0 0C200 -20 -10 40 0 0C0 70 0 70 0 0C100 0 -1 0 5 0C5.01 0 -100 0 10 0")
    assert parameter(loop.segment(1),Insertion.HALF_LENGTH) == 0.5
    for i in range(4):
        check(loop.segment(i))
    var tiny = InkVertex(1e-220,0,0)
    var zero = InkVertex(0,0,0)
    assert abs(parameter(BezierSegment(zero,zero,zero,tiny,BezierKind.CUBIC),
                         Insertion.HALF_LENGTH)-0.7937005259840998) < 1e-10
    var big = import_svg_path("M999999999000 0 C999999999000 0 999999999000 0 999999999080 0")
    assert parameter(big.segment(0),Insertion.HALF_LENGTH) == parameter(s,Insertion.HALF_LENGTH)

    var book = Studio()
    var p = import_svg_path("M0 0C-15 -12 2 -160 200 10V110H0Z M30 40V70H70V40Z",filled=True)
    p._knots[3].outgoing = BezierKind.CUBIC
    p._knots[3].out_x = -200
    p.even_odd = True
    book.append_curve(p^,0x445599FF,2,0,filled=True)
    var draft = AnchorSet(book.curves[0],6)
    draft.select(True)
    draft.toggle(70,70,1)
    assert insert_points(draft,book,0,Insertion.HALF_LENGTH,True) == 6
    assert draft.count == 6 and draft.path.count() == 14 and draft.focus == 11
    assert draft.path._knots[7].loop == 8 and draft.path._knots[13].loop == 6
    assert draft.path.even_odd and draft.path.closed and book.curves[0].count() == 8
    for i in range(4):
        var old = book.curves[0].segment(i)
        var cut = parameter(old,Insertion.HALF_LENGTH)
        var left = draft.path.segment(2*i)
        var right = draft.path.segment(2*i+1)
        assert not draft.chosen[2*i] and draft.chosen[2*i+1]
        assert abs(chords(left,1)-chords(right,1)) < 1e-6
        for j in range(33):
            var t = Float64(j)/32
            var a = old.at(t)
            var b = left.at(t/cut) if t <= cut else right.at((t-cut)/(1-cut))
            assert abs(a.x-b.x) < 1e-10 and abs(a.y-b.y) < 1e-10
    print("Passed half-length insertion, stationary handles, reversals, scale, compound seam and shape")
