"""Compound fractional selections keep contours, winding and local origins."""
from std.collections import List
from moxi.pixel_lasso import MaskRow, PixelVertex
from moxi.pixel_marquee import PixelMarquee


def box(mut points: List[PixelVertex], x: Float64, y: Float64,
        size: Float64, reverse: Bool = False):
    points.append(PixelVertex(x,y))
    points.append(PixelVertex(x if reverse else x+size,y+size if reverse else y))
    points.append(PixelVertex(x+size,y+size))
    points.append(PixelVertex(x+size if reverse else x,y if reverse else y+size))


def reject(points: List[PixelVertex], ends: List[Int], even_odd: Bool = True):
    var failed = False
    try:
        _ = PixelMarquee.polygon(points,ends=ends,even_odd=even_odd)
    except:
        failed = True
    assert failed


def main() raises:
    var points = List[PixelVertex]()
    box(points,0,0,128)
    var frame = PixelMarquee.polygon(points)
    assert frame.lasso.contour_count() == 1 and frame.lasso.contour_end(0) == 4
    assert frame == PixelMarquee.polygon(points,ends=[4])
    box(points,63.25,31.5,32)
    var ends: List[Int] = [4,8]
    var ring = PixelMarquee.polygon(points,ends=ends)
    var solid = PixelMarquee.polygon(points,ends=ends,even_odd=False)
    assert ring != solid and ring != PixelMarquee.polygon(points)
    assert ring.lasso.contour_count() == 2 and ring.lasso.contour_end(0) == 4
    assert ring.coverage(63,32) == 64 and ring.coverage(64,32) == 0
    assert solid.coverage(63,32) == 255 and solid.coverage(64,32) == 255
    var reversed = List[PixelVertex]()
    box(reversed,0,0,128)
    box(reversed,63.25,31.5,32,True)
    for radius in range(3):
        var a = PixelMarquee.polygon(points,radius,ends=ends)
        var b = PixelMarquee.polygon(reversed,radius,ends=ends,even_odd=False).local(57,-12)
        assert b.lasso.point(4) == PixelVertex(6.25,43.5)
        var values = MaskRow(0)
        for y in range(-3,132):
            var level = b.row(-9,y+12,64,values)
            for j in range(64):
                var actual = level if level >= 0 else Int(values[j])
                assert actual == Int(a.coverage(j+48,y))
    var malformed: List[List[Int]] = [[-1,8],[2,8],[4,3],[4,7],[4,9],[4,6,8]]
    for invalid in malformed:
        reject(points,invalid)
    ends[0] = 3
    points.clear()
    assert ring.lasso.contour_end(0) == 4 and ring.coverage(64,32) == 0
    box(points,0,0,8)
    box(points,4,4,8)
    box(points,20,0,8)
    var xor_mask = PixelMarquee.polygon(points,ends=[4,8,12])
    var union_mask = PixelMarquee.polygon(points,ends=[4,8,12],even_odd=False)
    assert xor_mask.coverage(5,5) == 0 and union_mask.coverage(5,5) == 255
    for mask in [xor_mask,union_mask]:
        assert mask.coverage(2,2) == 255 and mask.coverage(21,2) == 255
        assert mask.coverage(15,3) == 0
    points.clear()
    box(points,0,0,8)
    box(points,0,0,8,True)
    reject(points,[4,8])
    reject(points,[4,8],False)
    # Opposite diagonals cross midway between the two vertex heights.
    var a = PixelVertex(0,0)
    var b = PixelVertex(8,0)
    var c = PixelVertex(0,8)
    var d = PixelVertex(8,8)
    var pair = PixelMarquee.polygon([a,b,c,a,b,d],ends=[3,6])
    var both = PixelMarquee.polygon([a,b,c,a,b,d],ends=[3,6],even_odd=False)
    for y in range(8):
        for x in range(8):
            var p = 128 if x+y == 7 else 255 if x+y < 7 else 0
            var q = 128 if x == y else 255 if x > y else 0
            var value = 128 if p == 128 or q == 128 else abs(p-q)
            assert Int(pair.coverage(x,y)) == value
            assert Int(both.coverage(x,y)) == max(p,q)
    points.clear()
    ends.clear()
    for i in range(128):
        box(points,Float64(i),Float64(i),512-2*Float64(i))
        ends.append(len(points))
    reject(points,ends,False)
    print("compound lasso checks passed")
